import 'dart:async';
import 'dart:convert';

import 'json_helpers.dart';
import 'saved_topic_index.dart';
import 'snapshot_retention.dart';

typedef TdReadKey = (int, String, String);

class _PendingCacheCommands {
  int count = 0;
  final liveFields = <TdReadKey, Map<String, int>>{};
}

/// Only reads with a TDLib update contract live here. Search, history, auth,
/// transactions, downloads and media/signalling requests never enter this cache.
class TdReadCache {
  TdReadCache({
    this.maximumEntries = SnapshotRetention.entries,
    this.maximumBytes = SnapshotRetention.bytes,
  });

  final int maximumEntries;
  final int maximumBytes;
  final _weights = <TdReadKey, int>{};
  final _discardWhenIdle = <TdReadKey>{};
  int _retainedBytes = 0;

  Map<String, int> get debugSnapshot => {
    'entries': _values.length,
    'estimatedBytes': _retainedBytes,
    'pending': _pending.length,
    'mergeEntries': _fields.length,
    'commandEntries': _commands.values.fold(
      0,
      (count, commands) => count + commands.liveFields.length,
    ),
    'deferredEvictions': _discardWhenIdle.length,
  };

  /// Keep field/version state until an in-flight snapshot has merged its live
  /// updates. Evicting it early can turn a late response into a stale overwrite.
  bool _protected(TdReadKey key) =>
      _pending.containsKey(key) ||
      (key.$2 == 'getUser' && _pending.containsKey((key.$1, 'getMe', '')));

  void evictEntity(int client, String entityType, int id) {
    final method = entityMethods[entityType];
    if (method == null) return;
    final key = (client, method, '$id');
    if (_protected(key)) {
      _discardWhenIdle.add(key);
    } else {
      _remove(key);
    }
  }

  SnapshotRetentionMode _retentionMode = SnapshotRetentionMode.foreground;

  void setRetentionMode(SnapshotRetentionMode mode) {
    _retentionMode = mode;
    _trim();
  }

  void _trim() {
    final entries = _retentionMode.entries.clamp(0, maximumEntries);
    final bytes = _retentionMode.bytes.clamp(0, maximumBytes);
    while (_failures.length > entries) {
      _failures.remove(_failures.keys.first);
    }
    if (_values.length <= entries && _retainedBytes <= bytes) return;
    var count = _values.length;
    var weight = _retainedBytes;
    final evictions = <TdReadKey>[];
    for (final key in _values.keys) {
      if (count <= entries && weight <= bytes) break;
      if (_protected(key)) continue;
      evictions.add(key);
      count--;
      weight -= _weights[key] ?? 0;
    }
    for (final key in evictions) {
      _remove(key);
    }
  }

  void _finishRead(TdReadKey key, Future<Map<String, dynamic>> future) {
    if (identical(_pending[key], future)) _pending.remove(key);
    if (!_protected(key)) _fields.remove(key);
    if (key.$2 == 'getMe' && !_pending.containsKey(key)) {
      // A cold getMe can overlap updates for any user of this client until the
      // response identifies which user is the account owner.
      _fields.removeWhere(
        (candidate, _) =>
            candidate.$1 == key.$1 &&
            candidate.$2 == 'getUser' &&
            !_protected(candidate),
      );
    }
    for (final candidate in _discardWhenIdle.toList(growable: false)) {
      if (!_protected(candidate)) _remove(candidate);
    }
    _trim();
  }

  static const methods = {
    'getChat',
    'getUser',
    'getMe',
    'getUserFullInfo',
    'getBasicGroup',
    'getBasicGroupFullInfo',
    'getSupergroup',
    'getSupergroupFullInfo',
    'getOption',
    'getChatFolder',
    'getGroupCall',
    'getUserPrivacySettingRules',
    'getContacts',
    'getScopeNotificationSettings',
    'getStickerSet',
  };
  static const transientMethods = {
    'getSavedAnimations',
    'getFavoriteStickers',
    'getRecentStickers',
    'getInstalledStickerSets',
    ..._volatileReads,
  };
  // Share a concurrent read without keeping mutable file/message state.
  static const _volatileReads = {
    'getFile',
    'getMessage',
    'getMessageLocally',
    'getMessageProperties',
  };
  final _transientPending =
      <(int, String, Duration?), Future<Map<String, dynamic>>>{};
  static const entityMethods = {
    'user': 'getUser',
    'userFullInfo': 'getUserFullInfo',
    'basicGroup': 'getBasicGroup',
    'basicGroupFullInfo': 'getBasicGroupFullInfo',
    'supergroup': 'getSupergroup',
    'supergroupFullInfo': 'getSupergroupFullInfo',
    'groupCall': 'getGroupCall',
    'chat': 'getChat',
  };
  final _values = <TdReadKey, Map<String, dynamic>>{};
  final _complete = <TdReadKey>{};
  final _pending = <TdReadKey, Future<Map<String, dynamic>>>{};
  final _failures = <TdReadKey, (Object, StackTrace)>{};
  final _fields = <TdReadKey, Map<String, int>>{};
  final _generations = <int, int>{};
  final _selfIds = <int, int>{};
  final _endedCalls = <(int, int)>{};
  final _contacts = <(int, int), bool>{};
  final _commands = <int, _PendingCacheCommands>{};
  int _revision = 0;

  TdReadKey? key(int client, Map<String, dynamic> request) {
    final method = request.type;
    if (!methods.contains(method)) return null;
    if (method == 'getMe') {
      final id = _selfIds[client];
      return id == null ? (client, 'getMe', '') : (client, 'getUser', '$id');
    }
    final id = switch (method) {
      'getChat' => request.int64('chat_id'),
      'getUser' || 'getUserFullInfo' => request.int64('user_id'),
      'getBasicGroup' ||
      'getBasicGroupFullInfo' => request.int64('basic_group_id'),
      'getSupergroup' ||
      'getSupergroupFullInfo' => request.int64('supergroup_id'),
      'getChatFolder' => request.integer('chat_folder_id'),
      'getGroupCall' => request.integer('group_call_id'),
      'getStickerSet' => request.int64('set_id'),
      _ => null,
    };
    final name = method == 'getOption'
        ? request.str('name')
        : method == 'getUserPrivacySettingRules'
        ? request.obj('setting')?.type
        : method == 'getScopeNotificationSettings'
        ? request.obj('scope')?.type
        : null;
    if (id == null && name == null && method != 'getContacts') return null;
    return (client, method!, id?.toString() ?? name ?? '');
  }

  Map<String, dynamic>? cached(int client, Map<String, dynamic> request) {
    final k = key(client, request);
    if (k == null || !_complete.contains(k)) return null;
    final value = _values.remove(k);
    if (value != null) _values[k] = value;
    return value == null ? null : Map.of(value);
  }

  Future<Map<String, dynamic>> read(
    int client,
    Map<String, dynamic> request,
    Future<Map<String, dynamic>> Function() fetch, {
    bool refresh = false,
    Duration? requestTimeout,
  }) {
    final k = key(client, request);
    if (k == null) {
      if (!transientMethods.contains(request.type)) return fetch();
      final volatile = _volatileReads.contains(request.type);
      if (refresh && volatile) return fetch();
      final transient = (
        client,
        jsonEncode(request),
        volatile ? requestTimeout : null,
      );
      final running = _transientPending[transient];
      if (running != null) return running;
      final generation = _generations[client] ?? 0;
      late final Future<Map<String, dynamic>> result;
      result = Future<Map<String, dynamic>>.sync(fetch)
          .then((value) {
            if ((_generations[client] ?? 0) != generation)
              throw StateError('Closed TDLib client');
            return value;
          })
          .whenComplete(() {
            if (identical(_transientPending[transient], result))
              _transientPending.remove(transient);
          });
      _transientPending[transient] = result;
      return result;
    }
    final pending = _pending[k];
    if (pending != null) return pending;
    if (!refresh) {
      final value = cached(client, request);
      if (value != null) return Future.value(value);
      final failed = _failures[k];
      if (failed != null) return Future.error(failed.$1, failed.$2);
    }
    _failures.remove(k);
    final checkpoint = _revision;
    final generation = _generations[client] ?? 0;
    final responseFuture = Completer<Map<String, dynamic>>();
    late final Future<Map<String, dynamic>> future;
    future = responseFuture.future
        .then((response) {
          if ((_generations[client] ?? 0) != generation) {
            throw StateError('TDLib read belongs to a closed client');
          }
          if (!identical(_pending[k], future))
            throw StateError('TDLib read invalidated by a command');
          final next = <String, dynamic>{...response};
          for (final field in (_fields[k] ?? {}).entries) {
            if (field.value > checkpoint)
              next[field.key] = _values[k]?[field.key];
          }
          if (request.type == 'getContacts') {
            final ids = {...?next.int64Array('user_ids')};
            for (final entry in _contacts.entries) {
              if (entry.key.$1 != client) continue;
              if (entry.value) {
                ids.add(entry.key.$2);
              } else {
                ids.remove(entry.key.$2);
              }
            }
            next['user_ids'] = ids.toList();
            next['total_count'] = ids.length;
            _contacts.removeWhere((entry, _) => entry.$1 == client);
          }
          if (request.type == 'getMe') {
            final id = next.int64('id');
            final userKey = (client, 'getUser', '$id');
            for (final field in (_fields[userKey] ?? {}).entries) {
              if (field.value > checkpoint)
                next[field.key] = _values[userKey]?[field.key];
            }
          }
          _normalizeCall(client, k.$2, next);
          final self = request.type == 'getMe' ? next.int64('id') : null;
          if (self != null) {
            _selfIds[client] = self;
            final userKey = (client, 'getUser', '$self');
            _put(userKey, next, complete: true);
            if (k != userKey) _remove(k);
          } else {
            _put(k, next, complete: true);
          }
          return Map<String, dynamic>.of(next);
        })
        .catchError((Object error, StackTrace stack) {
          if ((_generations[client] ?? 0) == generation &&
              identical(_pending[k], future))
            _failures[k] = (error, stack);
          Error.throwWithStackTrace(error, stack);
        })
        .whenComplete(() {
          _finishRead(k, future);
        });
    _pending[k] = future;
    // Register the read before dispatching, including synchronous transports
    // that publish an update while sending the request.
    responseFuture.complete(Future<Map<String, dynamic>>.sync(fetch));
    return future;
  }

  void _put(
    TdReadKey key,
    Map<String, dynamic> value, {
    bool complete = false,
    bool live = false,
    Iterable<String>? changedFields,
  }) {
    _values.remove(key);
    _values[key] = Map.of(value);
    _retainedBytes -= _weights[key] ?? 0;
    _weights[key] = snapshotRetentionBytes(value);
    _retainedBytes += _weights[key]!;
    if (complete) _complete.add(key);
    _failures.remove(key);
    final revision = ++_revision;
    final keys = changedFields ?? value.keys;
    // Old revisions can never supersede a future read. Keep this merge
    // metadata only while a read can still use it.
    if (_protected(key)) {
      final fields = _fields.putIfAbsent(key, () => {});
      for (final field in keys) {
        fields[field] = revision;
      }
    }
    final commands = live ? _commands[key.$1] : null;
    if (commands != null) {
      final fields = commands.liveFields.putIfAbsent(key, () => {});
      for (final field in keys) {
        fields[field] = revision;
      }
    }
    _trim();
  }

  void _patch(TdReadKey key, Map<String, dynamic> patch) {
    // Only the received fields supersede a concurrently running snapshot.
    _put(
      key,
      {...?_values[key], ...patch},
      complete: _complete.contains(key),
      live: true,
      changedFields: patch.keys,
    );
  }

  void _remove(TdReadKey key) {
    _retainedBytes -= _weights.remove(key) ?? 0;
    _discardWhenIdle.remove(key);
    _values.remove(key);
    _complete.remove(key);
    _fields.remove(key);
    _commands[key.$1]?.liveFields.remove(key);
    _failures.remove(key);
  }

  final _savedTopics = <int, SavedTopicIndex>{};
  SavedTopicIndex savedTopics(int client) =>
      _savedTopics.putIfAbsent(client, SavedTopicIndex.new);

  void clearClient(int client) {
    _savedTopics.remove(client);
    _generations[client] = (_generations[client] ?? 0) + 1;
    for (final key in _values.keys.where((k) => k.$1 == client).toList()) {
      _remove(key);
    }
    _failures.removeWhere((k, _) => k.$1 == client);
    _pending.removeWhere((k, _) => k.$1 == client);
    _fields.removeWhere((key, _) => key.$1 == client);
    _commands.remove(client)?.liveFields.clear();
    _transientPending.removeWhere((k, _) => k.$1 == client);
    _selfIds.remove(client);
    _endedCalls.removeWhere((k) => k.$1 == client);
    _contacts.removeWhere((k, _) => k.$1 == client);
    _discardWhenIdle.removeWhere((key) => key.$1 == client);
  }

  void _normalizeCall(int client, String method, Map<String, dynamic> value) {
    if (method == 'getGroupCall') {
      final id = value.integer('id');
      if (id != null &&
          value.boolean('is_active') == false &&
          (value.integer('scheduled_start_date') ?? 0) == 0)
        _endedCalls.add((client, id));
      if (_endedCalls.contains((client, id))) {
        value['is_active'] = false;
        value['scheduled_start_date'] = 0;
      }
    }
    if (method == 'getChat') {
      final video = value.obj('video_chat');
      if (video != null &&
          _endedCalls.contains((client, video.integer('group_call_id')))) {
        value['video_chat'] = {
          ...video,
          'group_call_id': 0,
          'has_participants': false,
        };
      }
    }
  }

  bool isCallEnded(int client, int id) => _endedCalls.contains((client, id));

  void ingest(int client, Map<String, dynamic> update) {
    final type = update.type;
    if (type == 'updateSavedMessagesTopic') {
      final topic = update.obj('topic');
      if (topic != null) savedTopics(client).ingest(topic);
      return;
    }
    if (type == 'updateNewChat') {
      final chat = update.obj('chat');
      final id = chat?.int64('id');
      if (chat != null && id != null) {
        final next = Map<String, dynamic>.of(chat);
        _normalizeCall(client, 'getChat', next);
        _put((client, 'getChat', '$id'), next, complete: true, live: true);
      }
      return;
    }
    final binding = switch (type) {
      'updateUser' => ('getUser', 'user', 'id'),
      'updateUserFullInfo' => ('getUserFullInfo', 'user_full_info', 'user_id'),
      'updateBasicGroup' => ('getBasicGroup', 'basic_group', 'id'),
      'updateBasicGroupFullInfo' => (
        'getBasicGroupFullInfo',
        'basic_group_full_info',
        'basic_group_id',
      ),
      'updateSupergroup' => ('getSupergroup', 'supergroup', 'id'),
      'updateSupergroupFullInfo' => (
        'getSupergroupFullInfo',
        'supergroup_full_info',
        'supergroup_id',
      ),
      'updateGroupCall' => ('getGroupCall', 'group_call', 'id'),
      'updateStickerSet' => ('getStickerSet', 'sticker_set', 'id'),
      _ => null,
    };
    if (binding != null) {
      final value = update.obj(binding.$2);
      final id = binding.$3 == 'id'
          ? value?.int64('id')
          : update.int64(binding.$3);
      if (value == null || id == null) return;
      final next = Map<String, dynamic>.of(value);
      _normalizeCall(client, binding.$1, next);
      _put((client, binding.$1, '$id'), next, complete: true, live: true);
      if (type == 'updateUser' && value.containsKey('is_contact')) {
        final contact = value.boolean('is_contact') ?? false;
        if (_pending.containsKey((client, 'getContacts', '')))
          _contacts[(client, id)] = contact;
        final key = (client, 'getContacts', '');
        final current = _values[key];
        if (current != null) {
          final ids = {...?current.int64Array('user_ids')};
          if (contact) {
            ids.add(id);
          } else {
            ids.remove(id);
          }
          _patch(key, {'user_ids': ids.toList(), 'total_count': ids.length});
        }
      }
      if (type == 'updateGroupCall' && isCallEnded(client, id)) {
        for (final k
            in _values.keys
                .where((k) => k.$1 == client && k.$2 == 'getChat')
                .toList()) {
          final chat = Map<String, dynamic>.of(_values[k]!);
          if (chat.obj('video_chat')?.integer('group_call_id') != id) continue;
          _normalizeCall(client, 'getChat', chat);
          _patch(k, {'video_chat': chat['video_chat']});
        }
      }
      return;
    }
    if (type == 'updateUserStatus') {
      final id = update.int64('user_id');
      if (id != null)
        _patch(
          (client, 'getUser', '$id'),
          {'id': id, 'status': update['status']},
        );
    } else if (type == 'updateOption') {
      final name = update.str('name');
      final value = update.obj('value');
      if (name == null || value == null) return;
      _put((client, 'getOption', name), value, complete: true, live: true);
      if (name == 'my_id') {
        final id = value.int64('value');
        if (id != null && id != 0) _selfIds[client] = id;
      }
    } else if (type == 'updateScopeNotificationSettings') {
      final scope = update.obj('scope')?.type,
          settings = update.obj('notification_settings');
      if (scope != null && settings != null)
        _put(
          (client, 'getScopeNotificationSettings', scope),
          settings,
          complete: true,
          live: true,
        );
    } else if (type == 'updateUserPrivacySettingRules') {
      final name = update.obj('setting')?.type;
      final rules = update.obj('rules');
      if (name != null && rules != null)
        _put(
          (client, 'getUserPrivacySettingRules', name),
          rules,
          complete: true,
        );
    } else if (type == 'updateChatFolders') {
      final infos =
          update.objects('chat_folders') ??
          update.objects('chat_folder_infos') ??
          [];
      final ids = <String>{};
      for (final info in infos) {
        final id = info.integer('id') ?? info.integer('chat_folder_id');
        if (id == null) continue;
        ids.add('$id');
        _complete.remove((client, 'getChatFolder', '$id'));
        // FolderInfo is partial: preserve rule details and hydrate only when absent.
        _patch(
          (client, 'getChatFolder', '$id'),
          {
            for (final field in [
              'name',
              'title',
              'icon',
              'icon_name',
              'color_id',
            ])
              if (info.containsKey(field)) field: info[field],
          },
        );
      }
      for (final k
          in _values.keys
              .where(
                (k) =>
                    k.$1 == client &&
                    k.$2 == 'getChatFolder' &&
                    !ids.contains(k.$3),
              )
              .toList()) {
        _remove(k);
      }
    } else {
      final chatId = update.int64('chat_id');
      if (chatId == null) return;
      final field = chatUpdateFields[type];
      if (field == null) return;
      final patch = <String, dynamic>{
        for (final name in field)
          if (update.containsKey(name)) name: update[name],
      };
      if (type == 'updateChatReplyMarkup' &&
          update.containsKey('reply_markup_message')) {
        patch['reply_markup_message_id'] =
            update.obj('reply_markup_message')?.int64('id') ?? 0;
      }
      if (type == 'updateChatPosition') {
        final position = update.obj('position');
        final old = _values[(client, 'getChat', '$chatId')];
        if (position != null) {
          final list = position.obj('list');
          String listKey(Map<String, dynamic>? l) =>
              '${l?.type}:${l?.integer('chat_folder_id')}';
          patch['positions'] = [
            for (final p
                in old?.objects('positions') ?? <Map<String, dynamic>>[])
              if (listKey(p.obj('list')) != listKey(list)) p,
            if ((position.int64('order') ?? 0) > 0) position,
          ];
        }
      }
      _normalizeCall(client, 'getChat', patch);
      _patch((client, 'getChat', '$chatId'), patch);
    }
  }

  static const _chatCommandFields = <String, List<String>>{
    'setChatTitle': ['title'],
    'setChatPhoto': ['photo'],
    'setChatPermissions': ['permissions'],
    'setChatNotificationSettings': ['notification_settings'],
    'toggleChatIsMarkedAsUnread': ['is_marked_as_unread'],
    'viewMessages': [
      'unread_count',
      'last_read_inbox_message_id',
      'unread_mention_count',
      'unread_reaction_count',
    ],
    'readAllChatMentions': ['unread_mention_count'],
    'readAllChatReactions': ['unread_reaction_count'],
    'setChatMessageAutoDeleteTime': ['message_auto_delete_time'],
    'setChatAvailableReactions': ['available_reactions'],
  };

  static const _userCommandFields = <String, List<String>>{
    'setName': ['first_name', 'last_name'],
    'setUsername': ['usernames'],
    'setProfilePhoto': ['profile_photo'],
    'deleteProfilePhoto': ['profile_photo'],
  };

  /// Live field versions are needed only while a command that affects cached
  /// reads is waiting for a reply. Accounts never share a command batch.
  Future<Map<String, dynamic>> runCommand(
    int client,
    Map<String, dynamic> request,
    Future<Map<String, dynamic>> Function() send,
  ) {
    final type = request.type;
    if (!_chatCommandFields.containsKey(type) &&
        !_userCommandFields.containsKey(type) &&
        !const {
          'setChatDescription',
          'setScopeNotificationSettings',
          'setBio',
          'editChatFolder',
        }.contains(type)) {
      return send();
    }
    final batch = _commands.putIfAbsent(client, _PendingCacheCommands.new);
    final checkpoint = _revision;
    batch.count++;
    return Future<Map<String, dynamic>>.sync(send)
        .then((response) {
          if (identical(_commands[client], batch)) {
            _commandCompleted(client, request, checkpoint);
          }
          return response;
        })
        .whenComplete(() {
          batch.count--;
          if (batch.count == 0 && identical(_commands[client], batch)) {
            _commands.remove(client);
          }
        });
  }

  /// Invalidate only fields unconfirmed by a subsequent update so the next
  /// reader can hydrate once if the command response preceded its update.
  void _commandCompleted(
    int client,
    Map<String, dynamic> request,
    int checkpoint,
  ) {
    final type = request.type;
    final chatId = request.int64('chat_id');
    final fields = _chatCommandFields[type];
    if (chatId != null && fields != null)
      _invalidateUnlessUpdated(
        (client, 'getChat', '$chatId'),
        fields,
        checkpoint,
      );
    if (chatId != null && type == 'setChatDescription') {
      final chat = _values[(client, 'getChat', '$chatId')];
      final peer = chat?.obj('type');
      final sg = peer?.int64('supergroup_id'),
          bg = peer?.int64('basic_group_id');
      if (sg != null)
        _invalidateUnlessUpdated(
          (client, 'getSupergroupFullInfo', '$sg'),
          ['description'],
          checkpoint,
        );
      if (bg != null)
        _invalidateUnlessUpdated(
          (client, 'getBasicGroupFullInfo', '$bg'),
          ['description'],
          checkpoint,
        );
    }
    if (type == 'setScopeNotificationSettings') {
      final scope = request.obj('scope')?.type,
          settings = request.obj('notification_settings');
      if (scope != null && settings != null)
        _invalidateUnlessUpdated(
          (client, 'getScopeNotificationSettings', scope),
          settings.keys.toList(),
          checkpoint,
        );
    }
    final self = _selfIds[client];
    if (self != null) {
      final userFields = _userCommandFields[type];
      if (userFields != null)
        _invalidateUnlessUpdated(
          (client, 'getUser', '$self'),
          userFields,
          checkpoint,
        );
      if (type == 'setBio')
        _invalidateUnlessUpdated(
          (client, 'getUserFullInfo', '$self'),
          ['bio'],
          checkpoint,
        );
    }
    if (type == 'editChatFolder') {
      final id = request.integer('chat_folder_id');
      final folder = request.obj('folder') ?? request.obj('chat_folder');
      if (id != null && folder != null)
        _put((client, 'getChatFolder', '$id'), folder, complete: true);
    }
  }

  void _invalidateUnlessUpdated(
    TdReadKey key,
    List<String> fields,
    int checkpoint,
  ) {
    final liveFields = _commands[key.$1]?.liveFields[key];
    if (fields.every((field) => (liveFields?[field] ?? 0) > checkpoint)) return;
    _complete.remove(key);
    _failures.remove(key);
    _pending.remove(key);
  }

  static const chatUpdateFields = <String, List<String>>{
    'updateChatTitle': ['title'],
    'updateChatPhoto': ['photo'],
    'updateChatVideoChat': ['video_chat'],
    'updateChatPermissions': ['permissions'],
    'updateChatNotificationSettings': ['notification_settings'],
    'updateChatReadInbox': ['last_read_inbox_message_id', 'unread_count'],
    'updateChatReadOutbox': ['last_read_outbox_message_id'],
    'updateChatIsMarkedAsUnread': ['is_marked_as_unread'],
    'updateChatUnreadMentionCount': ['unread_mention_count'],
    'updateMessageMentionRead': ['unread_mention_count'],
    'updateChatUnreadReactionCount': ['unread_reaction_count'],
    'updateMessageUnreadReactions': ['unread_reaction_count'],
    'updateChatLastMessage': ['last_message', 'positions'],
    'updateChatDraftMessage': ['draft_message', 'positions'],
    'updateChatPosition': [],
    'updateChatEmojiStatus': ['emoji_status'],
    'updateChatAccentColors': [
      'accent_color_id',
      'profile_accent_color_id',
      'background_custom_emoji_id',
      'profile_background_custom_emoji_id',
    ],
    'updateChatMessageAutoDeleteTime': ['message_auto_delete_time'],
    'updateChatBackground': ['background'],
    'updateChatTheme': ['theme'],
    'updateChatAvailableReactions': ['available_reactions'],
    'updateChatBlockList': ['block_list'],
    'updateChatActionBar': ['action_bar'],
    'updateChatDefaultDisableNotification': ['default_disable_notification'],
    'updateChatHasProtectedContent': ['has_protected_content'],
    'updateChatReplyMarkup': ['reply_markup_message_id'],
  };
}
