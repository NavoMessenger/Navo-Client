import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';

import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../tdlib/telegram_entity_store.dart';
import 'chat_snapshot_merge.dart';
import 'draft_session_store.dart';

typedef ChatStateKey = ({int accountSlot, int chatId});
typedef ForumTopicStateKey = ({int accountSlot, int chatId, int threadId});

@immutable
class ChatSharedState {
  const ChatSharedState({
    required this.key,
    required this.raw,
    required this.revision,
  });

  final ChatStateKey key;
  final Map<String, dynamic> raw;
  final int revision;

  int get lastReadInboxMessageId =>
      raw.int64('last_read_inbox_message_id') ?? 0;
  int get lastReadOutboxMessageId =>
      raw.int64('last_read_outbox_message_id') ?? 0;
  int get unreadCount => raw.integer('unread_count') ?? 0;
  int get unreadMentionCount => raw.integer('unread_mention_count') ?? 0;
  int get unreadReactionCount => raw.integer('unread_reaction_count') ?? 0;
  bool get isMarkedUnread => raw.boolean('is_marked_as_unread') ?? false;
}

@immutable
class ChatStatePatch {
  const ChatStatePatch(this.values);
  final Map<String, dynamic> values;
}

@immutable
class OptimisticChatMutation {
  const OptimisticChatMutation({
    required this.id,
    required this.key,
    required this.generation,
    required this.appliedRevision,
    required this.before,
    required this.fields,
  });

  final int id;
  final ChatStateKey key;
  final int generation;
  final int appliedRevision;
  final Map<String, dynamic> before;
  final Set<String> fields;
}

@immutable
class ChatStateChange {
  const ChatStateChange(
    this.key,
    this.revision,
    this.fields, {
    this.remoteDraftUpdate = false,
  });
  final bool remoteDraftUpdate;
  final ChatStateKey key;
  final int revision;
  final Set<String> fields;
}

/// Kept even after the complete entity is evicted. Only the fixed projection
/// is copied out, so updates cannot mutate an already published snapshot.
final class _ChatSyncState {
  // Complete payloads have one evictable owner: TelegramEntityStore. Keep only
  // synchronization cursors and small identity fields outside that cache.
  static const _syncFields = [
    'id',
    '@type',
    'title',
    'type',
    'positions',
    'last_read_inbox_message_id',
    'last_read_outbox_message_id',
    'unread_count',
    'unread_mention_count',
    'unread_reaction_count',
    'is_marked_as_unread',
  ];

  static const _absent = Object();
  final _values = List<dynamic>.filled(_syncFields.length, _absent);
  int revision = 0;
  int entityRevision = 0;
  bool authoritative = false;
  Set<String> lastChanged = const {};
  Map<String, int>? optimistic;

  void update(Map<String, dynamic> next) {
    for (var i = 0; i < _syncFields.length; i++) {
      final name = _syncFields[i];
      final value = next[name];
      _values[i] = value == null && !next.containsKey(name) ? _absent : value;
    }
  }

  Map<String, dynamic> project(Map<String, dynamic>? cached) {
    if (cached != null) {
      var matches = true;
      for (var i = 0; i < _syncFields.length; i++) {
        final value = _values[i];
        if (!identical(value, _absent) && cached[_syncFields[i]] != value) {
          matches = false;
          break;
        }
      }
      if (matches) return cached;
    }
    return {
      if (cached == null) 'navo_partial': true,
      ...?cached,
      for (var i = 0; i < _syncFields.length; i++)
        if (!identical(_values[i], _absent)) _syncFields[i]: _values[i],
    };
  }
}

/// The single account-scoped projection of chat metadata shared by list rows,
/// search results, chat chrome and profile surfaces.
class ChatStateStore extends ChangeNotifier {
  ChatStateStore._() : _client = TdClient.shared;

  @visibleForTesting
  ChatStateStore.forTesting(this._client);

  static final ChatStateStore shared = ChatStateStore._();

  static const updateTypes = {
    'updateNewChat',
    'updateChat',
    'updateChatVideoChat',
    'updateChatBackground',
    'updateChatTheme',
    'updateChatTitle',
    'updateChatPhoto',
    'updateChatNotificationSettings',
    'updateChatLastMessage',
    'updateChatPosition',
    'updateChatDraftMessage',
    'updateChatReadInbox',
    'updateChatReadOutbox',
    'updateChatUnreadMentionCount',
    'updateMessageMentionRead',
    'updateChatUnreadReactionCount',
    'updateMessageUnreadReactions',
    'updateChatIsMarkedAsUnread',
    'updateMessageSendSucceeded',
    'updateMessageSendFailed',
    'updateMessageContent',
    'updateNewMessage',
    'updateDeleteMessages',
  };

  final TdClient _client;
  final _states = <ChatStateKey, _ChatSyncState>{};
  // Initial chat snapshots often publish the same set of field names. Share
  // membership for optimistic bookkeeping only, preserving event iteration order.
  Set<String> _lastShape = const {};
  final Map<ChatStateKey, Set<_ChatStateSignal>> _signals = {};
  final Map<ChatStateKey, List<Map<String, dynamic>>> _pendingUpdates = {};
  final _chatRefreshes =
      <ChatStateKey, ({Future<void> future, Set<String> changedFields})>{};
  final Map<int, int> _slotGenerations = {};
  final _changes = StreamController<ChatStateChange>.broadcast(sync: true);
  // Process-lifetime singleton; TdClient has the same lifetime.
  // ignore: cancel_subscriptions
  StreamSubscription<TdScopedUpdate>? _updates;
  int _revisionCounter = 0;
  int _mutationCounter = 0;

  Map<String, dynamic>? _raw(ChatStateKey key) {
    final sync = _states[key];
    if (sync == null) return null;
    final cached = TelegramEntityStore.shared.cachedForSlot(
      key.accountSlot,
      TelegramEntityType.chat,
      key.chatId,
      includePartial: true,
    );
    return sync.project(cached);
  }

  Map<String, int> get debugSnapshot => {
    'syncStates': _states.length,
    'signals': _signals.length,
    'pendingChats': _pendingUpdates.length,
    'refreshes': _chatRefreshes.length,
    'retainedPayloads': 0,
  };

  Stream<ChatStateChange> get changes {
    _ensureStarted();
    return _changes.stream;
  }

  ChatSharedState? state(int chatId, {int? accountSlot}) {
    _ensureStarted();
    final key = (
      accountSlot: accountSlot ?? _client.activeSlot,
      chatId: chatId,
    );
    final raw = _raw(key);
    if (raw == null) return null;
    return ChatSharedState(
      key: key,
      raw: raw,
      revision: _states[key]?.revision ?? 0,
    );
  }

  int revision(int chatId, {int? accountSlot}) {
    final key = (
      accountSlot: accountSlot ?? _client.activeSlot,
      chatId: chatId,
    );
    return _states[key]?.revision ?? 0;
  }

  ValueListenable<int> signal(int chatId, {int? accountSlot}) {
    _ensureStarted();
    final key = (
      accountSlot: accountSlot ?? _client.activeSlot,
      chatId: chatId,
    );
    return _ChatStateSignal(this, key);
  }

  void seedChat(Map<String, dynamic> chat, {int? accountSlot}) {
    _ensureStarted();
    final id = chat.int64('id');
    if (id == null || id == 0) return;
    final slot = accountSlot ?? _client.activeSlot;
    final key = (accountSlot: slot, chatId: id);
    final current = _raw(key);
    // `seedChat` receives a complete TDLib chat object. Preserve only fields
    // that the supplied object truly omits. Preserving every current field
    // made an earlier `last_message: null` permanent even after getChat had
    // returned the actual latest message.
    final merged = <String, dynamic>{...chat};
    if (current != null) {
      for (final field in chatSyncFields) {
        if (!merged.containsKey(field) && current.containsKey(field)) {
          merged[field] = current[field];
        }
      }
    }
    _commit(key, merged, _changedFields(current, merged), authoritative: true);
    final pending = _pendingUpdates.remove(key);
    if (pending != null) {
      for (final update in pending) {
        _ingestForSlot(slot, update);
      }
    }
  }

  OptimisticChatMutation applyOptimistic(
    int chatId,
    ChatStatePatch patch, {
    int? accountSlot,
  }) {
    _ensureStarted();
    final slot = accountSlot ?? _client.activeSlot;
    final key = (accountSlot: slot, chatId: chatId);
    final current = Map<String, dynamic>.of(
      _raw(key) ?? {'id': chatId, 'navo_partial': true},
    );
    final next = Map<String, dynamic>.of(current)..addAll(patch.values);
    _commit(key, next, patch.values.keys.toSet());
    _rememberOptimisticFields(key, patch.values.keys);
    return OptimisticChatMutation(
      id: ++_mutationCounter,
      key: key,
      generation: _slotGenerations[slot] ?? 0,
      appliedRevision: _states[key]?.revision ?? 0,
      before: current,
      fields: Set.unmodifiable(patch.values.keys),
    );
  }

  OptimisticChatMutation applyOptimisticPositions(
    int chatId,
    Iterable<Map<String, dynamic>> positions, {
    int? accountSlot,
  }) {
    final slot = accountSlot ?? _client.activeSlot;
    final key = (accountSlot: slot, chatId: chatId);
    final raw = _raw(key) ?? <String, dynamic>{'id': chatId};
    final holder = <String, dynamic>{
      'positions': [...?raw.objects('positions')],
    };
    for (final position in positions) {
      _mergePosition(holder, position);
    }
    return applyOptimistic(
      chatId,
      ChatStatePatch({'positions': holder['positions']}),
      accountSlot: slot,
    );
  }

  /// Reconcile one optimistic field only while this exact mutation still owns
  /// it. A response from an old view/account cannot replace newer state.
  OptimisticChatMutation? rebaseOptimisticField(
    OptimisticChatMutation owner,
    String field,
    Object? value,
  ) {
    if (!owner.fields.contains(field) ||
        (_slotGenerations[owner.key.accountSlot] ?? 0) != owner.generation ||
        _states[owner.key]?.optimistic?[field] != owner.appliedRevision) {
      return null;
    }
    final current = _raw(owner.key);
    if (current == null) return null;
    if (current[field] == value) return owner;
    final next = {...current, field: value};
    _commit(owner.key, next, {field});
    _rememberOptimisticFields(owner.key, [field]);
    return OptimisticChatMutation(
      id: owner.id,
      key: owner.key,
      generation: owner.generation,
      appliedRevision: _states[owner.key]!.revision,
      before: current,
      fields: {field},
    );
  }

  Future<void> rollbackOrRefresh(OptimisticChatMutation mutation) async {
    if ((_slotGenerations[mutation.key.accountSlot] ?? 0) !=
        mutation.generation) {
      return;
    }
    final current = _raw(mutation.key);
    if (current == null) return;
    final next = Map<String, dynamic>.of(current);
    final rollbackFields = <String>{};
    for (final field in mutation.fields) {
      if (_states[mutation.key]?.optimistic?[field] !=
          mutation.appliedRevision) {
        continue;
      }
      if (mutation.before.containsKey(field)) {
        next[field] = mutation.before[field];
      } else {
        next.remove(field);
      }
      rollbackFields.add(field);
    }
    if (rollbackFields.isEmpty) return;
    _commit(mutation.key, next, rollbackFields);
  }

  void _rememberOptimisticFields(ChatStateKey key, Iterable<String> fields) {
    final state = _states[key];
    if (state == null) return;
    // A no-op patch can still take over fields from the latest publication.
    // Keep the revisions needed by those optimistic tokens until superseded.
    for (final field in fields) {
      if (state.lastChanged.contains(field)) {
        (state.optimistic ??= {})[field] = state.revision;
      }
    }
  }

  Future<void> refreshChat(int chatId, {int? accountSlot}) async {
    _ensureStarted();
    final slot = accountSlot ?? _client.activeSlot;
    final key = (accountSlot: slot, chatId: chatId);
    final pending = _chatRefreshes[key];
    if (pending != null) return pending.future;
    final completion = Completer<void>();
    final changedFields = <String>{};
    _chatRefreshes[key] = (
      future: completion.future,
      changedFields: changedFields,
    );
    completion.complete(
      _refreshChat(key, slot, changedFields).whenComplete(() {
        if (identical(_chatRefreshes[key]?.future, completion.future)) {
          _chatRefreshes.remove(key);
        }
      }),
    );
    return completion.future;
  }

  Future<void> _refreshChat(
    ChatStateKey key,
    int slot,
    Set<String> changedFields,
  ) async {
    if (slot != _client.activeSlot) return;
    final generation = _slotGenerations[slot] ?? 0;
    final response = await _client.query({
      '@type': 'getChat',
      'chat_id': key.chatId,
    });
    if (slot != _client.activeSlot ||
        (_slotGenerations[slot] ?? 0) != generation) {
      return;
    }
    final current = _raw(key);
    final merged = mergeChatSnapshot(
      response,
      null,
      current,
      changedFields: changedFields,
    );
    _commit(key, merged, _changedFields(current, merged));
  }

  void clearSlot(int slot) {
    _slotGenerations[slot] = (_slotGenerations[slot] ?? 0) + 1;
    final keys = <ChatStateKey>{
      ..._states.keys.where((key) => key.accountSlot == slot),
      ..._signals.keys.where((key) => key.accountSlot == slot),
      ..._pendingUpdates.keys.where((key) => key.accountSlot == slot),
    };
    for (final key in keys) {
      _states.remove(key);
      for (final signal in _signals.remove(key) ?? <_ChatStateSignal>{}) {
        signal.dispose();
      }
      _pendingUpdates.remove(key);
    }
  }

  void _ensureStarted() {
    if (_updates != null) return;
    _updates = _client.subscribeAll(types: updateTypes).listen((event) {
      _ingestForSlot(event.slot, event.update);
    });
  }

  void _ingestForSlot(int slot, Map<String, dynamic> update) {
    if (update.type == 'updateNewChat') {
      final chat = update.obj('chat');
      if (chat != null) seedChat(chat, accountSlot: slot);
      return;
    }
    if (update.type == 'updateChat') {
      final chat = update.obj('chat');
      final id = chat?.int64('id');
      if (chat == null || id == null) return;
      final key = (accountSlot: slot, chatId: id);
      final current = _raw(key);
      final next = <String, dynamic>{...?current, ...chat};
      _commit(key, next, _changedFields(current, next), authoritative: true);
      return;
    }
    final chatId =
        update.int64('chat_id') ?? update.obj('message')?.int64('chat_id');
    if (chatId == null || chatId == 0) return;
    final key = (accountSlot: slot, chatId: chatId);
    final current = _raw(key);
    if (current == null || _states[key]?.authoritative != true) {
      final pending = _pendingUpdates.putIfAbsent(key, () => []);
      if (pending.length >= 32) pending.removeAt(0);
      pending.add(update);
      if (_pendingUpdates.length > 512) {
        _pendingUpdates.remove(_pendingUpdates.keys.first);
      }
      return;
    }
    final next = Map<String, dynamic>.of(current);
    final fields = <String>{};
    void setField(String field, dynamic value) {
      if (value == null && !update.containsKey(field)) return;
      next[field] = value;
      fields.add(field);
    }

    switch (update.type) {
      case 'updateChatVideoChat':
        setField('video_chat', update.obj('video_chat'));
      case 'updateChatBackground':
        next['background'] = update.obj('background');
        fields.add('background');
      case 'updateChatTheme':
        next['theme'] = update.obj('theme');
        fields.add('theme');
      case 'updateChatTitle':
        setField('title', update.str('title'));
      case 'updateChatPhoto':
        setField('photo', update.obj('photo'));
      case 'updateChatNotificationSettings':
        setField('notification_settings', update.obj('notification_settings'));
      case 'updateChatLastMessage':
        setField(
          'last_message',
          mergeLastMessageState(
            current.obj('last_message'),
            update.obj('last_message'),
          ),
        );
        if (update.containsKey('positions')) {
          setField('positions', update['positions']);
        }
      case 'updateChatPosition':
        _mergePosition(next, update.obj('position'));
        fields.add('positions');
      case 'updateChatDraftMessage':
        if (update.obj('draft_message') == null) {
          final clientId = _client.clientId(slot);
          if (clientId != null) {
            DraftSessionStore.forScope(clientId, 'chat')
              ..acknowledgeRemoteClear(chatId, 0)
              ..clearEntry(chatId, 0);
          }
        }
        setField('draft_message', update.obj('draft_message'));
        if (update.containsKey('positions')) {
          setField('positions', update['positions']);
        }
      case 'updateChatReadInbox':
        final cursor = update.int64('last_read_inbox_message_id');
        if (cursor != null &&
            cursor < (current.int64('last_read_inbox_message_id') ?? 0)) {
          return;
        }
        setField('last_read_inbox_message_id', cursor);
        setField('unread_count', update.integer('unread_count'));
      case 'updateChatReadOutbox':
        setField(
          'last_read_outbox_message_id',
          update.int64('last_read_outbox_message_id'),
        );
      case 'updateChatUnreadMentionCount':
      case 'updateMessageMentionRead':
        setField(
          'unread_mention_count',
          update.integer('unread_mention_count'),
        );
      case 'updateChatUnreadReactionCount':
      case 'updateMessageUnreadReactions':
        setField(
          'unread_reaction_count',
          update.integer('unread_reaction_count'),
        );
      case 'updateChatIsMarkedAsUnread':
        setField('is_marked_as_unread', update.boolean('is_marked_as_unread'));
      case 'updateMessageSendSucceeded':
      case 'updateMessageSendFailed':
        final last = current.obj('last_message');
        final message = update.obj('message');
        if (last == null ||
            message == null ||
            (last.int64('id') != update.int64('old_message_id') &&
                last.int64('id') != message.int64('id'))) {
          return;
        }
        setField('last_message', mergeLastMessageState(last, message));
      case 'updateMessageContent':
        final last = current.obj('last_message');
        if (last == null || last.int64('id') != update.int64('message_id')) {
          return;
        }
        setField('last_message', {...last, 'content': update['new_content']});
      case 'updateNewMessage':
        final message = update.obj('message');
        final currentLast = current.obj('last_message');
        if (message == null ||
            (currentLast != null &&
                (message.int64('id') ?? 0) < (currentLast.int64('id') ?? 0))) {
          return;
        }
        setField('last_message', message);
      case 'updateDeleteMessages':
        final last = current.obj('last_message');
        final deletedIds = update.int64Array('message_ids') ?? const <int>[];
        if (last == null || !deletedIds.contains(last.int64('id'))) return;
        next['last_message'] = null;
        fields.add('last_message');
      default:
        return;
    }
    _commit(
      key,
      next,
      fields,
      remoteDraftUpdate: update.type == 'updateChatDraftMessage',
    );
    // TDLib only reports that the current list tip was deleted; it does not
    // include the replacement. Rehydrate once so a live chat cannot retain a
    // blank preview beside a title and unread counter.
    if (update.type == 'updateDeleteMessages' &&
        fields.contains('last_message')) {
      unawaited(refreshChat(chatId, accountSlot: slot).catchError((_) {}));
    }
  }

  @visibleForTesting
  void applyUpdateForTesting(
    Map<String, dynamic> update, {
    required int accountSlot,
  }) => _ingestForSlot(accountSlot, update);

  void _mergePosition(
    Map<String, dynamic> chat,
    Map<String, dynamic>? position,
  ) {
    if (position == null) return;
    final list = position.obj('list');
    if (list == null) return;
    String keyOf(Map<String, dynamic> value) =>
        '${value.obj('list')?.type}:${value.obj('list')?.integer('chat_folder_id') ?? 0}';
    final positions = [...?chat.objects('positions')];
    positions.removeWhere((value) => keyOf(value) == keyOf(position));
    if ((position.int64('order') ?? 0) != 0) positions.add(position);
    chat['positions'] = positions;
  }

  Set<String> _changedFields(
    Map<String, dynamic>? before,
    Map<String, dynamic> after,
  ) => {
    ...after.keys.where((key) => before == null || before[key] != after[key]),
    if (before != null) ...before.keys.where((key) => !after.containsKey(key)),
  };

  void _commit(
    ChatStateKey key,
    Map<String, dynamic> next,
    Set<String> fields, {
    bool remoteDraftUpdate = false,
    bool authoritative = false,
  }) {
    final clientId = _client.clientId(key.accountSlot);
    final remoteDraft = next.obj('draft_message');
    if (clientId != null && remoteDraft != null) {
      final store = DraftSessionStore.forScope(clientId, 'chat');
      final text = TDParse.draftComposerText(remoteDraft);
      final replyId = remoteDraft.obj('reply_to')?.int64('message_id');
      if (store.shouldRejectRemoteNonEmpty(
        key.chatId,
        0,
        text: text,
        replyMessageId: replyId,
        remoteDate: remoteDraft.integer('date') ?? 0,
      )) {
        next = {...next, 'draft_message': null};
      } else if (store.hasRecentSent(key.chatId, 0)) {
        // A genuinely new draft from another device supersedes a pending
        // send-time clear even when this chat has no mounted composer.
        store.put(
          key.chatId,
          0,
          text: text,
          replyMessageId: replyId,
          serverDate: remoteDraft.integer('date') ?? 0,
        );
      }
    }
    final previous = _raw(key);
    final entities = TelegramEntityStore.shared;
    final state = _states.putIfAbsent(key, _ChatSyncState.new);
    if (authoritative) state.authoritative = true;
    final externalSnapshotChanged =
        entities.revisionForSlot(
          key.accountSlot,
          TelegramEntityType.chat,
          key.chatId,
        ) !=
        state.entityRevision;
    // getChat can publish to the canonical entity cache before seedChat runs.
    // Remember its revision, not a second payload, so that publication still
    // reaches list/header subscribers even when _raw already sees new data.
    final changedFields = {
      for (final field
          in externalSnapshotChanged ? {...fields, ...next.keys} : fields)
        if (externalSnapshotChanged ||
            previous == null ||
            previous[field] != next[field])
          field,
    };
    if (changedFields.isEmpty && !remoteDraftUpdate && previous != null) {
      return;
    }
    if (remoteDraftUpdate) changedFields.add('draft_message');
    state.update(next);
    final revision = ++_revisionCounter;
    state.revision = revision;
    final publishedFields = UnmodifiableSetView(changedFields);
    if (!setEquals(_lastShape, changedFields)) _lastShape = publishedFields;
    state.lastChanged = _lastShape;
    final optimistic = state.optimistic;
    if (optimistic != null) {
      optimistic.removeWhere((field, _) => changedFields.contains(field));
      if (optimistic.isEmpty) state.optimistic = null;
    }
    _chatRefreshes[key]?.changedFields.addAll(
      changedFields.where(chatSyncFields.contains),
    );
    // An optimistic mutation may be the first observation of a chat (for
    // example in a small unit of UI restored before getChat completes). Do not
    // turn that partial shape into an entity-cache snapshot: later views could
    // mistake the missing fields for authoritative chat data.
    if (state.authoritative) {
      entities.putForSlot(
        key.accountSlot,
        TelegramEntityType.chat,
        key.chatId,
        // Every caller builds and hands off its own map. Publish a read-only
        // view instead of copying an already private chat snapshot again.
        UnmodifiableMapView(next),
      );
      state.entityRevision = entities.revisionForSlot(
        key.accountSlot,
        TelegramEntityType.chat,
        key.chatId,
      );
    }
    final signals = _signals[key];
    if (signals != null) {
      for (final signal in signals.toList()) {
        signal.value = revision;
      }
    }
    _changes.add(
      ChatStateChange(
        key,
        revision,
        publishedFields,
        remoteDraftUpdate: remoteDraftUpdate,
      ),
    );
    notifyListeners();
  }

  @visibleForTesting
  void resetForTesting() {
    for (final slot in _states.keys.map((key) => key.accountSlot).toSet()) {
      TelegramEntityStore.shared.clearSlot(slot);
    }
    for (final signals in _signals.values) {
      for (final signal in signals) {
        signal.dispose();
      }
    }
    _states.clear();
    _lastShape = const {};
    _signals.clear();
    _pendingUpdates.clear();
    _chatRefreshes.clear();
    _slotGenerations.clear();
  }
}

/// A UI-held handle; the store retains it only while it has subscribers.
class _ChatStateSignal extends ValueNotifier<int> {
  _ChatStateSignal(this.store, this.key)
    : super(store._states[key]?.revision ?? 0);
  final ChatStateStore store;
  final ChatStateKey key;

  @override
  void addListener(VoidCallback listener) {
    value = store._states[key]?.revision ?? 0;
    super.addListener(listener);
    store._signals.putIfAbsent(key, () => {}).add(this);
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (!hasListeners) {
      final signals = store._signals[key];
      signals?.remove(this);
      if (signals?.isEmpty ?? false) store._signals.remove(key);
    }
  }
}
