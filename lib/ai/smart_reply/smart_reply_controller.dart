//
//  smart_reply_controller.dart
//
//  Private-chat AI auto-reply: prefs, per-chat enable, TDLib listener + send.
//

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../settings/keyword_blocker.dart';
import '../../auth/local_account_scope.dart';
import '../../summary/summary_controller.dart';
import '../../summary/summary_history.dart';
import '../../tdlib/json_helpers.dart';
import '../../tdlib/td_client.dart';
import '../../tdlib/td_models.dart';
import 'knowledge_base_store.dart';
import 'smart_reply_api.dart';

abstract interface class SmartReplyRuntime {
  int get slot;
  int get clientId;
  Stream<TdScopedUpdate> get updates;
  Stream<int> get accountChanges;
  bool owns(int slot, int clientId);
  Future<Map<String, dynamic>> query(
    Map<String, dynamic> request,
    int clientId,
  );
}

class _TdSmartReplyRuntime implements SmartReplyRuntime {
  final _td = TdClient.shared;
  @override
  int get slot => _td.activeSlot;
  @override
  int get clientId => _td.requestClientId;
  @override
  Stream<TdScopedUpdate> get updates =>
      _td.subscribeAll(types: const {'updateNewMessage'});
  @override
  Stream<int> get accountChanges => _td.onActiveClientChanged;
  @override
  bool owns(int slot, int clientId) =>
      _td.isClientActiveForSlot(slot, clientId);
  @override
  Future<Map<String, dynamic>> query(
    Map<String, dynamic> request,
    int clientId,
  ) => _td.queryTo(request, clientId);
}

typedef _ReplyOwner = ({int slot, int clientId, int generation});

enum SmartReplyMode { suggest, auto }

enum SmartReplyBehavior { off, suggest, auto }

class SmartReplySuggestion {
  SmartReplySuggestion({
    required this.chatId,
    required this.replyText,
    required this.replyToMessageId,
    required this.at,
    required this.accountSlot,
    required this.clientId,
    required this.generation,
  });

  final int chatId;
  final String replyText;
  final int replyToMessageId;
  final DateTime at;
  final int accountSlot;
  final int clientId;
  final int generation;
}

class SmartReplyController extends ChangeNotifier with AccountScopedLocalData {
  SmartReplyController({
    required SharedPreferences prefs,
    required SummaryController summary,
    required KnowledgeBaseStore knowledgeBase,
    SmartReplyRuntime? runtime,
    LocalAccountScope? scope,
    this.replyGenerator,
  }) : _prefs = prefs,
       _summary = summary,
       _knowledgeBase = knowledgeBase,
       _runtime = runtime ?? _TdSmartReplyRuntime() {
    bindAccountScope(prefs, () {
      _invalidateWork();
      _loadChatPrefs();
    }, scope: scope);
    _enabled = _prefs.getBool(_enabledKey) ?? false;
    _tone = _prefs.getString(_toneKey) ?? '';
    _mode = _prefs.getString(_modeKey) == SmartReplyMode.auto.name
        ? SmartReplyMode.auto
        : SmartReplyMode.suggest;
    _loadChatPrefs();
    _lastAiConfiguration = _aiConfiguration;
    _summary.addListener(_onAiConfigurationChanged);
  }

  static const _enabledKey = 'ai.smartReply.enabled';
  static const _toneKey = 'ai.smartReply.tone';
  static const _modeKey = 'ai.smartReply.mode';
  static const _chatPrefsKey = 'ai.smartReply.chatPrefs.v1';
  static const cooldown = Duration(seconds: 45);
  static const maxInFlight = 2;

  final SharedPreferences _prefs;
  final SummaryController _summary;
  final KnowledgeBaseStore _knowledgeBase;
  final SmartReplyRuntime _runtime;
  final Future<String> Function(String target, List<String> context)?
  replyGenerator;
  int _generation = 0;
  bool _disposed = false;
  StreamSubscription<int>? _accountChanges;

  late bool _enabled;
  late String _tone;
  late SmartReplyMode _mode;

  /// chatId → explicit preference. Missing key = default ON when master is enabled.
  final Map<int, bool> _chatPrefs = {};

  StreamSubscription<TdScopedUpdate>? _subscription;
  bool _started = false;

  final Map<int, _ChatGateCache> _gateCache = {};
  final Set<String> _handledMessageIds = {};
  final Map<int, DateTime> _lastReplyAt = {};
  final Map<int, Object> _busyChats = {};
  int _inFlight = 0;
  final Map<int, List<SmartReplySuggestion>> _suggestions = {};

  late (bool, String, String, String) _lastAiConfiguration;
  (bool, String, String, String) get _aiConfiguration => (
    _summary.isConfigured,
    _summary.baseUrl,
    _summary.model,
    _summary.effectiveApiKey,
  );

  void _onAiConfigurationChanged() {
    final next = _aiConfiguration;
    if (next == _lastAiConfiguration) return;
    _lastAiConfiguration = next;
    _invalidateWork();
  }

  bool get enabled => _enabled;
  String get tone => _tone;
  SmartReplyMode get mode => _mode;
  KnowledgeBaseStore get knowledgeBase => _knowledgeBase;

  SmartReplyBehavior get behavior {
    if (!_enabled) return SmartReplyBehavior.off;
    return _mode == SmartReplyMode.auto
        ? SmartReplyBehavior.auto
        : SmartReplyBehavior.suggest;
  }

  set behavior(SmartReplyBehavior value) {
    if (value == behavior) return;
    _enabled = value != SmartReplyBehavior.off;
    _mode = value == SmartReplyBehavior.auto
        ? SmartReplyMode.auto
        : SmartReplyMode.suggest;
    _prefs.setBool(_enabledKey, _enabled);
    _prefs.setString(_modeKey, _mode.name);
    _invalidateWork();
  }

  set enabled(bool value) {
    if (_enabled == value) return;
    _enabled = value;
    _invalidateWork();
    _prefs.setBool(_enabledKey, value);
    notifyListeners();
  }

  set tone(String value) {
    if (_tone == value) return;
    _tone = value;
    _prefs.setString(_toneKey, value);
    notifyListeners();
  }

  set mode(SmartReplyMode value) {
    if (_mode == value) return;
    _mode = value;
    _invalidateWork();
    _prefs.setString(_modeKey, value.name);
    notifyListeners();
  }

  List<SmartReplySuggestion> suggestionsFor(int chatId) =>
      _suggestions[chatId] ?? const [];

  void clearSuggestions(int chatId) {
    if (_suggestions.remove(chatId) == null) return;
    notifyListeners();
  }

  /// Sends a suggestion the user tapped and clears the strip.
  Future<bool> sendSuggestion(SmartReplySuggestion suggestion) async {
    final owner = (
      slot: suggestion.accountSlot,
      clientId: suggestion.clientId,
      generation: suggestion.generation,
    );
    if (!_owns(owner) || !_enabled) return false;
    try {
      await _runtime.query({
        '@type': 'sendMessage',
        'chat_id': suggestion.chatId,
        'input_message_content': {
          '@type': 'inputMessageText',
          'text': {
            '@type': 'formattedText',
            'text': suggestion.replyText,
            'entities': <dynamic>[],
          },
        },
        'reply_to': {
          '@type': 'inputMessageReplyToMessage',
          'message_id': suggestion.replyToMessageId,
        },
      }, owner.clientId);
      if (!_owns(owner)) return false;
      _lastReplyAt[suggestion.chatId] = DateTime.now();
      clearSuggestions(suggestion.chatId);
      return true;
    } catch (e) {
      debugPrint(
        'SmartReply suggestion send failed chat=${suggestion.chatId}: $e',
      );
      return false;
    }
  }

  bool? preferenceFor(int chatId) => _chatPrefs[chatId];

  /// Defaults to ON for all private chats unless the user opted out.
  bool isChatEnabled(int chatId) => _chatPrefs[chatId] != false;

  bool hasPreference(int chatId) => _chatPrefs.containsKey(chatId);

  void setChatEnabled(int chatId, bool value) {
    if (_chatPrefs[chatId] == value) return;
    _chatPrefs[chatId] = value;
    _saveChatPrefs();
    notifyListeners();
  }

  void clearChatPreference(int chatId) {
    if (_chatPrefs.remove(chatId) == null) return;
    _saveChatPrefs();
    notifyListeners();
  }

  void _loadChatPrefs() {
    _chatPrefs.clear();
    final raw = accountScope.read(_chatPrefsKey);
    if (raw == null || raw.isEmpty) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      for (final e in decoded.entries) {
        final id = int.tryParse('${e.key}');
        if (id == null) continue;
        final v = e.value;
        if (v is bool) {
          _chatPrefs[id] = v;
        }
      }
    } catch (e) {
      debugPrint('SmartReply chat prefs load failed: $e');
    }
  }

  void _saveChatPrefs() {
    final map = <String, bool>{};
    for (final e in _chatPrefs.entries) {
      map['${e.key}'] = e.value;
    }
    _prefs.setString(accountScope.key(_chatPrefsKey), jsonEncode(map));
  }

  /// Begin listening once authorized. Safe to call multiple times.
  void start() {
    if (_started) return;
    _started = true;
    _accountChanges = _runtime.accountChanges.listen((_) => _invalidateWork());
    _subscription = _runtime.updates.listen((event) {
      if (!_runtime.owns(event.slot, event.clientId)) return;
      _onUpdate(event.update);
    });
  }

  void stop() {
    _invalidateWork();
    _accountChanges?.cancel();
    _accountChanges = null;
    _subscription?.cancel();
    _subscription = null;
    _started = false;
  }

  @override
  void dispose() {
    _disposed = true;
    _summary.removeListener(_onAiConfigurationChanged);
    stop();
    super.dispose();
  }

  void _invalidateWork() {
    _generation++;
    _suggestions.clear();
    _gateCache.clear();
    _handledMessageIds.clear();
    _lastReplyAt.clear();
    _busyChats.clear();
    if (!_disposed) notifyListeners();
  }

  bool _owns(_ReplyOwner owner) =>
      !_disposed &&
      owner.generation == _generation &&
      _runtime.owns(owner.slot, owner.clientId);
  Future<Map<String, dynamic>> _query(
    _ReplyOwner owner,
    Map<String, dynamic> request,
  ) {
    if (!_owns(owner)) throw StateError('Reply owner expired');
    return _runtime.query(request, owner.clientId);
  }

  void _onUpdate(Map<String, dynamic> update) {
    if (update.type != 'updateNewMessage') return;
    if (!_enabled || !_summary.isConfigured) return;
    final raw = update.obj('message');
    if (raw == null) return;
    final chatId = raw.int64('chat_id');
    if (chatId != null) {
      final message = TDParse.message(raw);
      if (message != null && message.isOutgoing) {
        // User sent their own message — dismiss any pending suggestion.
        clearSuggestions(chatId);
      }
    }
    unawaited(_handleNewMessage(raw));
  }

  Future<void> _handleNewMessage(Map<String, dynamic> raw) async {
    final owner = (
      slot: _runtime.slot,
      clientId: _runtime.clientId,
      generation: _generation,
    );
    if (!_owns(owner)) return;
    final message = TDParse.message(raw);
    final chatId = raw.int64('chat_id');
    if (message == null ||
        message.isOutgoing ||
        message.isService ||
        chatId == null)
      return;
    final key = '$chatId:${message.id}';
    if (_handledMessageIds.contains(key) || !isChatEnabled(chatId)) return;
    final last = _lastReplyAt[chatId];
    if (last != null && DateTime.now().difference(last) < cooldown) return;
    if (_busyChats.containsKey(chatId) || _inFlight >= maxInFlight) return;
    final target = summaryLineForMessage(message).trim();
    if (target.isEmpty ||
        target.startsWith('[') ||
        KeywordBlocker.shared.matches(target))
      return;
    // Reserve both resources before the first await. Old tasks retain their
    // capacity until they finish, even when an account switch invalidates them.
    final token = Object();
    _busyChats[chatId] = token;
    _inFlight++;
    _handledMessageIds.add(key);
    if (_handledMessageIds.length > 400)
      _handledMessageIds.remove(_handledMessageIds.first);
    try {
      final gate = await _resolveGate(chatId, owner);
      if (!_owns(owner) || !gate.eligible) return;
      final contextLines = await _recentContext(
        chatId,
        excludeId: message.id,
        owner: owner,
      );
      if (!_owns(owner)) return;
      final kb = await _knowledgeBase.buildContextSnippet(target);
      if (!_owns(owner)) return;
      final reply = replyGenerator != null
          ? await replyGenerator!(target, contextLines)
          : await SmartReplyApi.generate(
              controller: _summary,
              languageCode: summaryUiLanguageCode(),
              targetMessage: target,
              contextLines: contextLines,
              chatTitle: gate.title,
              senderName: message.senderName,
              customTone: _tone,
              knowledgeSnippet: kb,
            );
      if (!_owns(owner) || !_enabled || !isChatEnabled(chatId)) return;
      final text = reply.trim();
      if (text.isEmpty) return;
      if (_mode == SmartReplyMode.suggest) {
        final list = [
          ..._suggestions[chatId] ?? const <SmartReplySuggestion>[],
        ];
        list.add(
          SmartReplySuggestion(
            chatId: chatId,
            replyText: text,
            replyToMessageId: message.id,
            at: DateTime.now(),
            accountSlot: owner.slot,
            clientId: owner.clientId,
            generation: owner.generation,
          ),
        );
        if (list.length > 3) list.removeAt(0);
        _suggestions[chatId] = list;
        notifyListeners();
        return;
      }
      await _query(owner, {
        '@type': 'sendMessage',
        'chat_id': chatId,
        'input_message_content': {
          '@type': 'inputMessageText',
          'text': {
            '@type': 'formattedText',
            'text': text,
            'entities': <dynamic>[],
          },
        },
        'reply_to': {
          '@type': 'inputMessageReplyToMessage',
          'message_id': message.id,
        },
      });
      if (_owns(owner)) _lastReplyAt[chatId] = DateTime.now();
    } catch (e) {
      if (_owns(owner)) _handledMessageIds.remove(key);
      debugPrint('SmartReply failed: ${e.runtimeType}');
    } finally {
      if (identical(_busyChats[chatId], token)) _busyChats.remove(chatId);
      _inFlight--;
    }
  }

  Future<_ChatGateCache> _resolveGate(int chatId, _ReplyOwner owner) async {
    final cached = _gateCache[chatId];
    if (cached != null &&
        DateTime.now().difference(cached.at) < const Duration(minutes: 10)) {
      return cached;
    }
    try {
      final chat = await _query(owner, {'@type': 'getChat', 'chat_id': chatId});
      final kind = TDParse.chatKind(chat);
      final title = chat.str('title') ?? '';
      if (kind != ChatKind.privateChat) {
        final gate = _ChatGateCache(
          eligible: false,
          title: title,
          at: DateTime.now(),
        );
        if (!_owns(owner)) return gate;
        _gateCache[chatId] = gate;
        return gate;
      }
      final type = chat.obj('type');
      final userId = type?.int64('user_id');
      var isBot = false;
      var isSelf = false;
      if (userId != null) {
        try {
          final me = await _query(owner, {'@type': 'getMe'});
          isSelf = me.int64('id') == userId;
        } catch (_) {}
        try {
          final user = await _query(owner, {
            '@type': 'getUser',
            'user_id': userId,
          });
          final ut = user.obj('type')?.type;
          isBot = ut == 'userTypeBot' || ut == 'userTypeRegularBot';
        } catch (_) {}
      }
      final gate = _ChatGateCache(
        eligible: !isBot && !isSelf,
        title: title,
        at: DateTime.now(),
      );
      if (!_owns(owner)) return gate;
      _gateCache[chatId] = gate;
      return gate;
    } catch (e) {
      debugPrint('SmartReply gate failed: $e');
      return _ChatGateCache(eligible: false, title: '', at: DateTime.now());
    }
  }

  /// Whether this chat is a private human chat eligible for smart reply UI.
  Future<bool> isEligiblePrivateChat(int chatId) async {
    final gate = await _resolveGate(chatId, (
      slot: _runtime.slot,
      clientId: _runtime.clientId,
      generation: _generation,
    ));
    return gate.eligible;
  }

  Future<List<String>> _recentContext(
    int chatId, {
    required int excludeId,
    required _ReplyOwner owner,
  }) async {
    try {
      final res = await _query(owner, {
        '@type': 'getChatHistory',
        'chat_id': chatId,
        'from_message_id': 0,
        'offset': 0,
        'limit': 12,
        'only_local': false,
      });
      final msgs = res.objects('messages') ?? const <Map<String, dynamic>>[];
      final lines = <String>[];
      for (final raw in msgs.reversed) {
        final id = raw.int64('id');
        if (id == excludeId) continue;
        final msg = TDParse.message(raw);
        if (msg == null || msg.isService) continue;
        final line = summaryLineForMessage(msg).trim();
        if (line.isEmpty) continue;
        final who = msg.isOutgoing ? 'Me' : (msg.senderName ?? 'Them');
        lines.add('$who: $line');
      }
      return lines;
    } catch (_) {
      return const [];
    }
  }
}

class _ChatGateCache {
  const _ChatGateCache({
    required this.eligible,
    required this.title,
    required this.at,
  });

  final bool eligible;
  final String title;
  final DateTime at;
}
