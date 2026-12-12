import 'dart:async';
import 'dart:collection';

import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../tdlib/connection_status.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';

/// The account-wide TDLib source; it has no dependency on a visible chat.
abstract class AutoReactionRuntime {
  int get slot;
  int get clientId;
  bool get ready;
  Listenable get connection;
  Stream<int> get accountChanges;
  Stream<TdScopedUpdate> get updates;
  bool owns(int slot, int clientId);
  Future<Map<String, dynamic>> query(
    Map<String, dynamic> request,
    int clientId,
  );
}

class _TdAutoReactionRuntime implements AutoReactionRuntime {
  final _client = TdClient.shared;
  final _connection = ConnectionStatus.shared;
  @override
  int get slot => _client.activeSlot;
  @override
  int get clientId => _client.clientId(slot) ?? 0;
  @override
  bool get ready =>
      _connection.isReady &&
      _client.latestConnectionStateType(clientId) == 'connectionStateReady' &&
      _client.isActiveAccountReady &&
      !_client.isShuttingDown;
  @override
  Listenable get connection => _connection;
  @override
  Stream<int> get accountChanges => _client.onActiveClientChanged;
  @override
  Stream<TdScopedUpdate> get updates => _client.subscribeAll();
  @override
  bool owns(int slot, int clientId) =>
      _client.isClientActiveForSlot(slot, clientId);
  @override
  Future<Map<String, dynamic>> query(
    Map<String, dynamic> request,
    int clientId,
  ) => _client.queryTo(request, clientId, timeout: const Duration(seconds: 10));
}

/// Settings and foreground-only processing for automatic 👍 reactions.
class AutoReactionController extends ChangeNotifier
    with WidgetsBindingObserver {
  AutoReactionController._()
    : _runtime = _TdAutoReactionRuntime(),
      _now = DateTime.now,
      _wait = Future<void>.delayed;
  @visibleForTesting
  AutoReactionController.forTesting(
    this._runtime, {
    DateTime Function()? now,
    Future<void> Function(Duration)? wait,
  }) : _now = now ?? DateTime.now,
       _wait = wait ?? Future<void>.delayed;
  static final AutoReactionController shared = AutoReactionController._();

  static const _prefix = 'autoReaction';
  static const _maxPending = 100;
  static const _maxAge = Duration(seconds: 60);
  static const _sendInterval = Duration(seconds: 1);

  final AutoReactionRuntime _runtime;
  final DateTime Function() _now;
  final Future<void> Function(Duration) _wait;
  final Queue<_ReactionCandidate> _pending = Queue<_ReactionCandidate>();
  final AutoReactionSeen _seen = AutoReactionSeen();
  SharedPreferences? _prefs;
  StreamSubscription<TdScopedUpdate>? _updates;
  StreamSubscription<int>? _accountChanges;
  bool _processing = false;
  bool _foreground = false;
  int? _acceptSince;
  DateTime? _lastSentAt;
  final Map<int, DateTime> _cooldowns = {};
  Timer? _cooldownTimer;
  int _generation = 0;

  String _key(String field, int slot) => '$_prefix.$field.slot.$slot';
  int get _slot => _runtime.slot;
  bool get privateEnabled => _prefs?.getBool(_key('private', _slot)) ?? false;
  bool get groupsEnabled => _prefs?.getBool(_key('groups', _slot)) ?? false;
  bool get channelsEnabled => _prefs?.getBool(_key('channels', _slot)) ?? false;
  Set<int> get excludedChatIds =>
      (_prefs?.getStringList(_key('excluded', _slot)) ?? const <String>[])
          .map(int.tryParse)
          .whereType<int>()
          .toSet();

  void initialize(SharedPreferences prefs) {
    if (_prefs != null) return;
    _prefs = prefs;
    WidgetsBinding.instance.addObserver(this);
    _foreground =
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    _runtime.connection.addListener(_onConnectionChanged);
    _accountChanges = _runtime.accountChanges.listen((_) {
      _resetWindow();
      notifyListeners();
      _onConnectionChanged();
    });
    _updates = _runtime.updates.listen((event) {
      if (!_runtime.owns(event.slot, event.clientId)) return;
      if (event.update.type == 'updateAuthorizationState' ||
          event.update.type == 'updateConnectionState') {
        _onConnectionChanged();
      }
      _onUpdate(event);
    });
    _onConnectionChanged();
  }

  Future<void> setPrivateEnabled(bool value) => _setEnabled('private', value);
  Future<void> setGroupsEnabled(bool value) => _setEnabled('groups', value);
  Future<void> setChannelsEnabled(bool value) => _setEnabled('channels', value);

  Future<void> _setEnabled(String field, bool value) async {
    final prefs = _prefs;
    if (prefs == null) return;
    final slot = _slot;
    if ((prefs.getBool(_key(field, slot)) ?? false) == value) return;
    _resetWindow();
    final write = prefs.setBool(_key(field, slot), value);
    notifyListeners();
    _onConnectionChanged();
    await write;
  }

  Future<void> setExcludedChatIds(Set<int> ids) async {
    final prefs = _prefs;
    if (prefs == null) return;
    final slot = _slot;
    final sorted = ids.toList()..sort();
    _resetWindow();
    final write = prefs.setStringList(
      _key('excluded', slot),
      sorted.map((id) => '$id').toList(),
    );
    notifyListeners();
    _onConnectionChanged();
    await write;
  }

  bool get _canAccept =>
      _foreground &&
      _runtime.ready &&
      !(_cooldowns[_runtime.clientId]?.isAfter(_now()) ?? false) &&
      (privateEnabled || groupsEnabled || channelsEnabled);

  void _onConnectionChanged() {
    if (!_canAccept) {
      if (_acceptSince != null || _pending.isNotEmpty) _resetWindow();
      return;
    }
    _acceptSince ??= _now().millisecondsSinceEpoch ~/ 1000;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _onConnectionChanged();
  }

  void _resetWindow() {
    _generation++;
    _acceptSince = null;
    _pending.clear();
    _seen.clear();
  }

  void _onUpdate(TdScopedUpdate event) {
    final update = event.update;
    if (update.type != 'updateNewMessage' || !_canAccept) return;
    final since = _acceptSince;
    final message = update.obj('message');
    if (since == null || message == null) return;
    final chatId = message.int64('chat_id');
    final messageId = message.int64('id');
    if (chatId == null ||
        messageId == null ||
        !isEligibleAutoReactionUpdate(update, since, excludedChatIds)) {
      return;
    }
    final slot = event.slot;
    final clientId = event.clientId;
    if (clientId == 0) return;
    final key = '$slot:$clientId:$chatId:$messageId';
    if (!_seen.add(key)) return;
    if (_pending.length == _maxPending) _pending.removeFirst();
    _pending.add(
      _ReactionCandidate(
        slot: slot,
        clientId: clientId,
        generation: _generation,
        chatId: chatId,
        messageId: messageId,
        receivedAt: _now(),
        sender: message.obj('sender_id'),
        isChannelPost: message.boolean('is_channel_post') ?? false,
      ),
    );
    if (!_processing) unawaited(_drain());
  }

  bool _owns(_ReactionCandidate item) =>
      item.generation == _generation &&
      _canAccept &&
      _runtime.owns(item.slot, item.clientId) &&
      !excludedChatIds.contains(item.chatId) &&
      _now().difference(item.receivedAt) <= _maxAge;

  Future<Map<String, dynamic>> _query(
    _ReactionCandidate item,
    Map<String, dynamic> request,
  ) => _runtime.query(request, item.clientId);

  Future<void> _drain() async {
    _processing = true;
    try {
      while (_pending.isNotEmpty) {
        final item = _pending.removeFirst();
        if (!_owns(item)) continue;
        try {
          await _process(item);
        } catch (error) {
          if (error is TdError && error.code == 429) {
            final cooldown = autoReactionFloodWait(error.message);
            _cooldowns[item.clientId] = _now().add(cooldown);
            if (_runtime.owns(item.slot, item.clientId)) {
              _resetWindow();
              _cooldownTimer?.cancel();
              _cooldownTimer = Timer(cooldown, _onConnectionChanged);
            }
          }
          final detail = error is TdError
              ? 'TDLib ${error.code}'
              : error.runtimeType.toString();
          debugPrint('[auto-reaction] skipped: $detail');
        }
      }
    } finally {
      _processing = false;
      if (_pending.isNotEmpty) unawaited(_drain());
    }
  }

  Future<void> _process(_ReactionCandidate item) async {
    final chat = await _query(item, {
      '@type': 'getChat',
      'chat_id': item.chatId,
    });
    if (!_owns(item)) return;
    final kind = TDParse.chatKind(chat);
    final type = chat.obj('type');
    if (kind == ChatKind.privateChat) {
      if (!privateEnabled) return;
      final peerId = type?.int64('user_id');
      if (peerId == null) return;
      final user = await _query(item, {'@type': 'getUser', 'user_id': peerId});
      if (!_owns(item) || user.obj('type')?.type != 'userTypeRegular') return;
      final me = await _query(item, {'@type': 'getMe'});
      if (!_owns(item) || me.int64('id') == peerId) return;
    } else if (kind == ChatKind.group) {
      if (!groupsEnabled || !await _allowedGroup(item, type)) return;
    } else if (kind == ChatKind.channel) {
      if (!channelsEnabled || !item.isChannelPost) return;
    } else {
      return;
    }
    if (!_owns(item)) return;
    final last = _lastSentAt;
    if (last != null) {
      final remaining = _sendInterval - _now().difference(last);
      if (remaining > Duration.zero) await _wait(remaining);
    }
    if (!_owns(item)) return;
    // Re-read immediately before sending: a manual reaction may have been added
    // while the chat/role lookups were in flight.
    final message = await _query(item, {
      '@type': 'getMessage',
      'chat_id': item.chatId,
      'message_id': item.messageId,
    });
    if (!_owns(item) ||
        message.boolean('is_outgoing') == true ||
        !isAutoReactionMessageContent(message.obj('content')?.type) ||
        hasChosenThumbsUp(message)) {
      return;
    }
    final available = await _query(item, {
      '@type': 'getMessageAvailableReactions',
      'chat_id': item.chatId,
      'message_id': item.messageId,
      'row_size': 25,
    });
    if (!_owns(item) || !hasAvailableThumbsUp(available)) return;
    _lastSentAt = _now();
    await _query(item, {
      '@type': 'addMessageReaction',
      'chat_id': item.chatId,
      'message_id': item.messageId,
      'reaction_type': {'@type': 'reactionTypeEmoji', 'emoji': '👍'},
      'is_big': false,
      'update_recent_reactions': false,
    });
  }

  Future<bool> _allowedGroup(
    _ReactionCandidate item,
    Map<String, dynamic>? type,
  ) async {
    if (type?.type != 'chatTypeSupergroup' &&
        type?.type != 'chatTypeBasicGroup') {
      return false;
    }
    final sender = item.sender;
    if (sender?.type == 'messageSenderChat') {
      if (!isAutoReactionGroupSender(item.chatId, sender, memberStatus: null)) {
        return false;
      }
    } else if (sender?.type == 'messageSenderUser') {
      final member = await _query(item, {
        '@type': 'getChatMember',
        'chat_id': item.chatId,
        'member_id': sender,
      });
      if (!_owns(item) ||
          !isAutoReactionGroupSender(
            item.chatId,
            sender,
            memberStatus: member.obj('status')?.type,
          )) {
        return false;
      }
      final userId = sender?.int64('user_id');
      if (userId == null) return false;
      final user = await _query(item, {'@type': 'getUser', 'user_id': userId});
      if (!_owns(item) || user.obj('type')?.type != 'userTypeRegular') {
        return false;
      }
    } else {
      return false;
    }
    if (type?.type == 'chatTypeSupergroup') {
      final groupId = type?.int64('supergroup_id');
      if (groupId == null) return false;
      final group = await _query(item, {
        '@type': 'getSupergroup',
        'supergroup_id': groupId,
      });
      if (!_owns(item) || group.boolean('is_direct_messages_group') != false) {
        return false;
      }
      final full = await _query(item, {
        '@type': 'getSupergroupFullInfo',
        'supergroup_id': groupId,
      });
      if (!_owns(item) || !isAutoReactionOrdinaryGroup(group, full)) {
        return false;
      }
    }
    return true;
  }

  @override
  void dispose() {
    _resetWindow();
    WidgetsBinding.instance.removeObserver(this);
    _runtime.connection.removeListener(_onConnectionChanged);
    _cooldownTimer?.cancel();
    unawaited(_updates?.cancel());
    unawaited(_accountChanges?.cancel());
    super.dispose();
  }
}

class _ReactionCandidate {
  const _ReactionCandidate({
    required this.slot,
    required this.clientId,
    required this.generation,
    required this.chatId,
    required this.messageId,
    required this.receivedAt,
    required this.sender,
    required this.isChannelPost,
  });
  final int slot;
  final int clientId;
  final int generation;
  final int chatId;
  final int messageId;
  final DateTime receivedAt;
  final Map<String, dynamic>? sender;
  final bool isChannelPost;
}

@visibleForTesting
bool isAutoReactionAdminStatus(String? type) =>
    type == 'chatMemberStatusCreator' ||
    type == 'chatMemberStatusAdministrator';

@visibleForTesting
bool isAutoReactionGroupSender(
  int chatId,
  Map<String, dynamic>? sender, {
  required String? memberStatus,
}) {
  if (sender?.type == 'messageSenderChat') {
    return sender?.int64('chat_id') == chatId;
  }
  return sender?.type == 'messageSenderUser' &&
      isAutoReactionAdminStatus(memberStatus);
}

@visibleForTesting
bool isAutoReactionOrdinaryGroup(
  Map<String, dynamic> group,
  Map<String, dynamic> fullInfo,
) =>
    group.boolean('is_direct_messages_group') == false &&
    fullInfo.int64('linked_chat_id') == 0;

@visibleForTesting
Duration autoReactionFloodWait(String message) {
  final match = RegExp(
    r'(?:retry after\s+|FLOOD_WAIT[_ ]?)(\d+)',
    caseSensitive: false,
  ).firstMatch(message);
  final seconds = int.tryParse(match?.group(1) ?? '') ?? 30;
  return Duration(seconds: seconds < 1 ? 1 : seconds);
}

@visibleForTesting
bool isAutoReactionMessageContent(String? type) =>
    type != null &&
    type.startsWith('message') &&
    !TDParse.isServiceContent(type);

@visibleForTesting
bool isEligibleAutoReactionUpdate(
  Map<String, dynamic> update,
  int acceptSince,
  Set<int> excludedChatIds,
) {
  if (update.type != 'updateNewMessage') return false;
  final message = update.obj('message');
  if (message == null ||
      message.int64('chat_id') == null ||
      message.int64('id') == null ||
      (message.integer('date') ?? 0) < acceptSince ||
      message.boolean('is_outgoing') == true ||
      !isAutoReactionMessageContent(message.obj('content')?.type) ||
      hasChosenThumbsUp(message)) {
    return false;
  }
  return !excludedChatIds.contains(message.int64('chat_id'));
}

@visibleForTesting
class AutoReactionSeen {
  AutoReactionSeen({this.capacity = 4096});
  final int capacity;
  final LinkedHashSet<String> _keys = LinkedHashSet<String>();

  bool add(String key) {
    if (!_keys.add(key)) return false;
    while (_keys.length > capacity) {
      _keys.remove(_keys.first);
    }
    return true;
  }

  void clear() => _keys.clear();
}

@visibleForTesting
bool hasChosenThumbsUp(Map<String, dynamic> message) =>
    TDParse.reactionsFrom(message).any((r) => r.emoji == '👍' && r.chosen);

@visibleForTesting
bool hasAvailableThumbsUp(Map<String, dynamic> available) {
  if (available.obj('unavailability_reason') != null ||
      available.boolean('are_tags') == true) {
    return false;
  }
  for (final field in const [
    'top_reactions',
    'recent_reactions',
    'popular_reactions',
  ]) {
    for (final reaction
        in available.objects(field) ?? const <Map<String, dynamic>>[]) {
      final type = reaction.obj('type');
      if (type?.type == 'reactionTypeEmoji' &&
          type?.str('emoji') == '👍' &&
          reaction.boolean('needs_premium') != true) {
        return true;
      }
    }
  }
  return false;
}
