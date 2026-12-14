import 'dart:async';

import 'package:flutter/foundation.dart';

import 'json_helpers.dart';
import 'snapshot_retention.dart';
import 'td_client.dart';
import 'user_read_refresh.dart';
import '../chat/chat_snapshot_merge.dart';

enum TelegramEntityType {
  chat,
  user,
  userFullInfo,
  basicGroup,
  basicGroupFullInfo,
  supergroup,
  supergroupFullInfo,
  chatPresence,
}

class TelegramEntityChange {
  const TelegramEntityChange(
    this.type,
    this.id, {
    required this.accountSlot,
    this.fields = const {},
  });

  final int accountSlot;
  final Set<String> fields;

  final TelegramEntityType type;
  final int id;
}

/// One LRU entry owns the payload and all metadata with its lifetime. Chat
/// versions follow the iteration order of the fixed chatSyncFields schema.
/// Only in-flight requests need a separate copy of a checkpoint.
final class _EntitySnapshot {
  _EntitySnapshot(this.value, this.revision, this.chatVersions)
    : weight = snapshotRetentionBytes(value);

  final Map<String, dynamic> value;
  final int revision;
  final int weight;
  final List<int?>? chatVersions;

  Map<String, int> checkpoint() {
    final result = <String, int>{};
    final versions = chatVersions;
    if (versions == null) return result;
    var i = 0;
    for (final field in chatSyncFields) {
      final version = versions[i++];
      if (version != null) result[field] = version;
    }
    return result;
  }

  Set<String> changedSince(Map<String, int> checkpoint) {
    final changed = <String>{};
    var i = 0;
    for (final field in chatSyncFields) {
      if (checkpoint[field] != chatVersions![i++]) changed.add(field);
    }
    return changed;
  }
}

/// Small account-scoped entity cache used by detail screens.
///
/// TDLib sends complete entity updates for users and groups. Keeping them here
/// prevents each screen from implementing a different update switch and makes
/// an account switch incapable of leaking the previous account's entities.
/// Account-scoped, Provider-compatible entity cache.
///
/// The class keeps the historical [TelegramEntityStore] name so existing
/// call-sites remain source compatible.  It is intentionally a
/// [ChangeNotifier]: consumers should select [revision] for a single entity,
/// rather than watching the whole cache.  This gives list rows, chat headers
/// and profile pages one request/update source without broad rebuilds.
class TelegramEntityStore extends ChangeNotifier {
  TelegramEntityStore._()
    : _testSlot = null,
      _testQuery = null,
      _testEvict = null,
      _maximumBytes = SnapshotRetention.bytes;

  @visibleForTesting
  TelegramEntityStore.forTesting({
    required int Function() activeSlot,
    required Future<Map<String, dynamic>> Function(Map<String, dynamic>) query,
    void Function(int slot, TelegramEntityType type, int id)? onEvict,
    int maximumBytes = SnapshotRetention.bytes,
  }) : _testSlot = activeSlot,
       _testQuery = query,
       _testEvict = onEvict,
       _maximumBytes = maximumBytes;

  final int Function()? _testSlot;
  final Future<Map<String, dynamic>> Function(Map<String, dynamic>)? _testQuery;
  final void Function(int slot, TelegramEntityType type, int id)? _testEvict;
  final int _maximumBytes;
  int get _activeSlot => _testSlot?.call() ?? _client.activeSlot;

  static final shared = TelegramEntityStore._();

  SnapshotRetentionMode _retentionMode = SnapshotRetentionMode.foreground;
  int _retainedBytes = 0;
  int get estimatedRetainedBytes => _retainedBytes;

  final _client = TdClient.shared;
  final _cache = <(int, TelegramEntityType, int), _EntitySnapshot>{};
  final _inFlight =
      <(int, TelegramEntityType, int), Future<Map<String, dynamic>>>{};
  final _slotGenerations = <int, int>{};
  final _failures = <(int, TelegramEntityType, int), (Object, StackTrace)>{};
  var _revisionCounter = 0;
  final _memberCounts = <(int, TelegramEntityType, int), int>{};
  final _memberCountRevisions = <(int, TelegramEntityType, int), int>{};

  int? memberCount(TelegramEntityType groupType, int id, {int? accountSlot}) =>
      _memberCounts[(accountSlot ?? _activeSlot, groupType, id)];

  int? onlineMemberCount(int chatId) => cached(
    TelegramEntityType.chatPresence,
    chatId,
  )?.integer('online_member_count');
  final _changes = StreamController<TelegramEntityChange>.broadcast();
  // Process-lifetime singleton; the subscription intentionally lives as long as
  // TdClient.shared and therefore has no earlier owner that can cancel it.
  // ignore: cancel_subscriptions
  StreamSubscription<TdScopedUpdate>? _subscription;

  Stream<TelegramEntityChange> get changes {
    _ensureStarted();
    return _changes.stream;
  }

  Map<String, dynamic>? cached(
    TelegramEntityType type,
    int id, {
    bool includePartial = false,
  }) => cachedForSlot(_activeSlot, type, id, includePartial: includePartial);

  Map<String, dynamic>? cachedForSlot(
    int slot,
    TelegramEntityType type,
    int id, {
    bool includePartial = false,
  }) {
    final key = (slot, type, id);
    final value = _touch(key);
    return !includePartial && value?['navo_partial'] == true ? null : value;
  }

  Map<String, dynamic>? _touch((int, TelegramEntityType, int) key) {
    final entry = _cache.remove(key);
    if (entry != null) _cache[key] = entry;
    return entry?.value;
  }

  /// Existing page reducers consume a single, normalized entity projection.
  Map<String, dynamic>? updateForChange(TelegramEntityChange change) {
    if (change.accountSlot != _activeSlot) return null;
    final value = cached(change.type, change.id, includePartial: true);
    if (value == null) return null;
    final (updateType, field, idField) = switch (change.type) {
      TelegramEntityType.user => ('updateUser', 'user', 'user_id'),
      TelegramEntityType.userFullInfo => (
        'updateUserFullInfo',
        'user_full_info',
        'user_id',
      ),
      TelegramEntityType.basicGroup => (
        'updateBasicGroup',
        'basic_group',
        'basic_group_id',
      ),
      TelegramEntityType.basicGroupFullInfo => (
        'updateBasicGroupFullInfo',
        'basic_group_full_info',
        'basic_group_id',
      ),
      TelegramEntityType.supergroup => (
        'updateSupergroup',
        'supergroup',
        'supergroup_id',
      ),
      TelegramEntityType.supergroupFullInfo => (
        'updateSupergroupFullInfo',
        'supergroup_full_info',
        'supergroup_id',
      ),
      TelegramEntityType.chatPresence => (
        'updateChatOnlineMemberCount',
        '',
        'chat_id',
      ),
      _ => ('', '', ''),
    };
    if (updateType.isEmpty) return null;
    if (change.type == TelegramEntityType.chatPresence)
      return {'@type': updateType, 'chat_id': change.id, ...value};
    if (change.type == TelegramEntityType.user &&
        (value['navo_partial'] == true ||
            (change.fields.isNotEmpty &&
                change.fields.every(
                  const {'id', 'status', 'navo_partial'}.contains,
                ))))
      return {
        '@type': 'updateUserStatus',
        'user_id': change.id,
        'status': value['status'],
      };
    final groupType = switch (change.type) {
      TelegramEntityType.basicGroup ||
      TelegramEntityType.basicGroupFullInfo => TelegramEntityType.basicGroup,
      TelegramEntityType.supergroup ||
      TelegramEntityType.supergroupFullInfo => TelegramEntityType.supergroup,
      _ => null,
    };
    final count = groupType == null ? null : memberCount(groupType, change.id);
    return {
      '@type': updateType,
      idField: change.id,
      field: {...value, if (count != null) 'member_count': count},
    };
  }

  static const entityUpdateTypes = {
    'updateUser',
    'updateUserFullInfo',
    'updateUserStatus',
    'updateBasicGroup',
    'updateBasicGroupFullInfo',
    'updateSupergroup',
    'updateSupergroupFullInfo',
    'updateChatOnlineMemberCount',
  };

  static bool isEntityUpdate(String? type) => entityUpdateTypes.contains(type);

  Future<Map<String, dynamic>>? queryEntity(
    Map<String, dynamic> request, {
    bool refreshFullInfo = false,
  }) => switch (request.type) {
    'getUser' => getUser(request.int64('user_id')!),
    'getUserFullInfo' => getUserFullInfo(
      request.int64('user_id')!,
      force: refreshFullInfo,
    ),
    'getBasicGroup' => getBasicGroup(request.int64('basic_group_id')!),
    'getBasicGroupFullInfo' => getBasicGroupFullInfo(
      request.int64('basic_group_id')!,
      force: refreshFullInfo,
    ),
    'getSupergroup' => getSupergroup(request.int64('supergroup_id')!),
    'getSupergroupFullInfo' => getSupergroupFullInfo(
      request.int64('supergroup_id')!,
      force: refreshFullInfo,
    ),
    _ => null,
  };

  /// Privacy-safe cache counters used by the process watchdog.
  int get entryCount => _cache.length;
  int get inFlightCount => _inFlight.length;

  /// Drops only least-recently-used snapshots. Active consumers can rehydrate
  /// them through the existing account-scoped single-flight request path.
  void trimForMemoryPressure({bool background = false}) => setRetentionMode(
    background
        ? SnapshotRetentionMode.background
        : SnapshotRetentionMode.pressure,
  );

  void setRetentionMode(SnapshotRetentionMode mode) {
    _retentionMode = mode;
    _trim();
    if (_testSlot == null) _client.setReadCacheRetentionMode(mode);
  }

  void clearSlot(int slot) {
    _slotGenerations[slot] = (_slotGenerations[slot] ?? 0) + 1;
    final keys = _cache.keys.where((key) => key.$1 == slot).toList();
    for (final key in keys) {
      _removeSnapshot(key);
    }
    _inFlight.removeWhere((key, _) => key.$1 == slot);
    _failures.removeWhere((key, _) => key.$1 == slot);
    _memberCounts.removeWhere((key, _) => key.$1 == slot);
    _memberCountRevisions.removeWhere((key, _) => key.$1 == slot);
  }

  /// Revision for a single active-account entity.  Use with
  /// `context.select<TelegramEntityStore, int>` so unrelated TDLib updates do
  /// not rebuild the consumer.
  int revision(TelegramEntityType type, int id) =>
      _cache[(_activeSlot, type, id)]?.revision ?? 0;

  int revisionForSlot(int slot, TelegramEntityType type, int id) =>
      _cache[(slot, type, id)]?.revision ?? 0;

  Future<Map<String, dynamic>> getChat(int chatId, {bool force = false}) =>
      _queryCached(TelegramEntityType.chat, chatId, {
        '@type': 'getChat',
        'chat_id': chatId,
      }, force: force);

  Map<String, int> chatCheckpoint(int chatId) =>
      _cache[(_activeSlot, TelegramEntityType.chat, chatId)]?.checkpoint() ??
      {};

  Map<String, dynamic> mergeChatResponse(
    int chatId,
    Map<String, dynamic> response,
    Map<String, int> checkpoint,
  ) {
    final key = (_activeSlot, TelegramEntityType.chat, chatId);
    return mergeChatSnapshot(
      response,
      null,
      _cache[key]?.value,
      changedFields: _cache[key]?.changedSince(checkpoint),
    );
  }

  Future<Map<String, dynamic>> getUser(int userId) => _queryCached(
    TelegramEntityType.user,
    userId,
    {'@type': 'getUser', 'user_id': userId},
  );

  Future<Map<String, dynamic>> getUserFullInfo(
    int userId, {
    bool force = false,
  }) => _queryCached(TelegramEntityType.userFullInfo, userId, {
    '@type': 'getUserFullInfo',
    'user_id': userId,
  }, force: force);

  Future<Map<String, dynamic>> getBasicGroup(int groupId) => _queryCached(
    TelegramEntityType.basicGroup,
    groupId,
    {'@type': 'getBasicGroup', 'basic_group_id': groupId},
  );

  Future<Map<String, dynamic>> getBasicGroupFullInfo(
    int groupId, {
    bool force = false,
  }) => _queryCached(TelegramEntityType.basicGroupFullInfo, groupId, {
    '@type': 'getBasicGroupFullInfo',
    'basic_group_id': groupId,
  }, force: force);

  Future<Map<String, dynamic>> getSupergroup(int supergroupId) => _queryCached(
    TelegramEntityType.supergroup,
    supergroupId,
    {'@type': 'getSupergroup', 'supergroup_id': supergroupId},
  );

  Future<Map<String, dynamic>> getSupergroupFullInfo(
    int supergroupId, {
    bool force = false,
  }) => _queryCached(TelegramEntityType.supergroupFullInfo, supergroupId, {
    '@type': 'getSupergroupFullInfo',
    'supergroup_id': supergroupId,
  }, force: force);

  Future<Map<String, dynamic>> _queryCached(
    TelegramEntityType type,
    int id,
    Map<String, dynamic> request, {
    bool force = false,
  }) async {
    force = force || isUserReadRefresh;
    _ensureStarted();
    final slot = _activeSlot;
    final key = (slot, type, id);
    final existing = _touch(key);
    if (!force && existing != null && existing['navo_partial'] != true)
      return existing;
    final failed = _failures[key];
    if (!force && failed != null) return Future.error(failed.$1, failed.$2);
    if (force) _failures.remove(key);
    final pending = _inFlight[key];
    if (pending != null) return pending;
    final generation = _slotGenerations[slot] ?? 0;
    final checkpoint = _revisionCounter;
    final entityRevision = _cache[key]?.revision;
    final fieldRevisions = type == TelegramEntityType.chat
        ? _cache[key]?.checkpoint() ?? const <String, int>{}
        : null;
    final response =
        _testQuery?.call(request) ??
        _client.queryTo(
          request,
          _client.clientId(slot) ?? _client.requestClientId,
          refresh: force,
        );
    final future = response.timeout(const Duration(seconds: 15)).then((value) {
      // Keep the result under the slot that initiated the request.  A
      // late response after account switching must never leak into the
      // newly active account's cache.
      if ((_slotGenerations[slot] ?? 0) == generation) {
        final merged = type == TelegramEntityType.chat
            ? mergeChatSnapshot(
                value,
                existing,
                _cache[key]?.value,
                changedFields: _cache[key]?.changedSince(fieldRevisions!),
              )
            : _cache[key]?.revision != entityRevision
            ? <String, dynamic>{...value, ...?_cache[key]?.value}
            : Map<String, dynamic>.of(value);
        merged.remove('navo_partial');
        _put(slot, type, id, merged, countCheckpoint: checkpoint);
        return merged;
      }
      return value;
    });
    _inFlight[key] = future;
    return future
        .catchError((Object error, StackTrace stack) {
          if ((_slotGenerations[slot] ?? 0) == generation)
            _failures[key] = (error, stack);
          Error.throwWithStackTrace(error, stack);
        })
        .whenComplete(() {
          if (identical(_inFlight[key], future)) _inFlight.remove(key);
          _trim();
        });
  }

  /// Allows stores which already receive a complete `chat` payload (notably
  /// `updateNewChat`) to seed the shared cache without another getChat call.
  void put(TelegramEntityType type, int id, Map<String, dynamic> value) {
    _ensureStarted();
    _put(_activeSlot, type, id, value);
  }

  /// Seeds an entity for the account that produced it. Async callers must
  /// capture their slot before awaiting so a late result can never be written
  /// under whichever account happens to be active later.
  void putForSlot(
    int slot,
    TelegramEntityType type,
    int id,
    Map<String, dynamic> value,
  ) {
    _ensureStarted();
    _put(slot, type, id, value);
  }

  void _put(
    int slot,
    TelegramEntityType type,
    int id,
    Map<String, dynamic> value, {
    int? countCheckpoint,
  }) {
    final key = (slot, type, id);
    final old = _cache.remove(key);
    final previous = old?.value;
    _failures.remove(key);
    if (old != null && identical(previous, value)) {
      _cache[key] = old;
      return;
    }
    final revision = ++_revisionCounter;
    List<int?>? versions;
    if (type == TelegramEntityType.chat) {
      versions =
          old?.chatVersions ?? List<int?>.filled(chatSyncFields.length, null);
      var i = 0;
      for (final field in chatSyncFields) {
        if (value.containsKey(field) &&
            (previous == null || previous[field] != value[field])) {
          versions[i] = revision;
        }
        i++;
      }
    }
    final entry = _EntitySnapshot(value, revision, versions);
    _cache[key] = entry;
    _retainedBytes += entry.weight - (old?.weight ?? 0);
    final groupType = switch (type) {
      TelegramEntityType.basicGroup ||
      TelegramEntityType.basicGroupFullInfo => TelegramEntityType.basicGroup,
      TelegramEntityType.supergroup ||
      TelegramEntityType.supergroupFullInfo => TelegramEntityType.supergroup,
      _ => null,
    };
    if (groupType != null) {
      final countKey = (slot, groupType, id);
      final count =
          value.integer('member_count') ??
          (type == TelegramEntityType.basicGroupFullInfo
              ? value.objects('members')?.length
              : null);
      if (count != null &&
          count >= 0 &&
          (groupType != TelegramEntityType.supergroup || count > 0) &&
          (countCheckpoint == null ||
              (_memberCountRevisions[countKey] ?? 0) <= countCheckpoint)) {
        _memberCounts[countKey] = count;
        _memberCountRevisions[countKey] = _revisionCounter;
      }
    }
    _trim();
    _changes.add(
      TelegramEntityChange(
        type,
        id,
        accountSlot: slot,
        fields: {
          for (final field in value.keys)
            if (previous == null || previous[field] != value[field]) field,
        },
      ),
    );
    // Selectors compare [revision]; a notify is cheap for consumers whose
    // selected entity did not change.
    notifyListeners();
  }

  void _trim() {
    final target = _retentionMode.entries;
    while (_failures.length > target) {
      _failures.remove(_failures.keys.first);
    }
    final limit = _retentionMode.bytes.clamp(0, _maximumBytes);
    if (_cache.length <= target && _retainedBytes <= limit) return;
    var count = _cache.length;
    var weight = _retainedBytes;
    final evictions = <(int, TelegramEntityType, int)>[];
    for (final key in _cache.keys) {
      if (count <= target && weight <= limit) break;
      if (_inFlight.containsKey(key)) continue;
      evictions.add(key);
      count--;
      weight -= _cache[key]!.weight;
    }
    for (final key in evictions) {
      _removeSnapshot(key);
    }
  }

  void _removeSnapshot((int, TelegramEntityType, int) key) {
    _retainedBytes -= _cache.remove(key)?.weight ?? 0;
    _memberCounts.remove(key);
    _memberCountRevisions.remove(key);
    if (_testSlot == null) {
      _client.evictReadEntity(key.$1, key.$2.name, key.$3);
    } else {
      _testEvict?.call(key.$1, key.$2, key.$3);
    }
  }

  void _ensureStarted() {
    if (_testSlot != null) return;
    _subscription ??= _client.subscribeAll(types: entityUpdateTypes).listen((
      event,
    ) {
      _ingest(event.update, event.slot);
    });
  }

  @visibleForTesting
  void applyUpdateForTesting(
    Map<String, dynamic> update, {
    required int accountSlot,
  }) => _ingest(update, accountSlot);

  void _ingest(Map<String, dynamic> update, int slot) {
    if (update.type == 'updateUserStatus') {
      final id = update.int64('user_id');
      if (id == null) return;
      final key = (slot, TelegramEntityType.user, id);
      _put(slot, TelegramEntityType.user, id, {
        ...?_cache[key]?.value,
        if (_cache[key] == null) 'navo_partial': true,
        'id': id,
        'status': update['status'],
      });
      return;
    }
    if (update.type == 'updateChatOnlineMemberCount') {
      final id = update.int64('chat_id');
      if (id != null)
        _put(slot, TelegramEntityType.chatPresence, id, {
          'online_member_count': update.integer('online_member_count') ?? 0,
        });
      return;
    }
    final entity = switch (update.type) {
      'updateUser' => (
        TelegramEntityType.user,
        update.obj('user'),
        update.obj('user')?.int64('id'),
      ),
      'updateUserFullInfo' => (
        TelegramEntityType.userFullInfo,
        update.obj('user_full_info'),
        update.int64('user_id'),
      ),
      'updateBasicGroup' => (
        TelegramEntityType.basicGroup,
        update.obj('basic_group'),
        update.obj('basic_group')?.int64('id'),
      ),
      'updateBasicGroupFullInfo' => (
        TelegramEntityType.basicGroupFullInfo,
        update.obj('basic_group_full_info'),
        update.int64('basic_group_id'),
      ),
      'updateSupergroup' => (
        TelegramEntityType.supergroup,
        update.obj('supergroup'),
        update.obj('supergroup')?.int64('id'),
      ),
      'updateSupergroupFullInfo' => (
        TelegramEntityType.supergroupFullInfo,
        update.obj('supergroup_full_info'),
        update.int64('supergroup_id'),
      ),
      _ => null,
    };
    if (entity == null) return;
    final (type, value, id) = entity;
    if (value == null || id == null) return;
    _put(slot, type, id, value);
  }

  @override
  void dispose() {
    _subscription?.cancel();
    _changes.close();
    super.dispose();
  }
}

/// Preferred Provider-facing name. Kept as a type alias so existing direct
/// users of [TelegramEntityStore] do not need a disruptive migration.
typedef TelegramEntityProvider = TelegramEntityStore;
