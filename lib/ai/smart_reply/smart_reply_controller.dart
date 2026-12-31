import 'package:Kelivo/navo/ai_device_check.dart';
import '../telegram/coordination.dart';
import '../telegram/sources.dart';

import '../../chat_tools/tools_store.dart' show topicOf, bodyOf;
import '../ai_safety.dart';
import '../completions_client.dart';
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
  ) => _td.queryTo(
    request,
    clientId,
    refresh: const {
      'getMessage',
      'getMessageProperties',
      'getChat',
    }.contains(request['@type']),
  );
}

typedef _ReplyScope = ({int chat, int topic});

class _ReplyBurst {
  Timer? timer;
  final candidates = <Map<String, dynamic>>[];
}

typedef _ReplyOwner = ({int slot, int clientId, int generation});

enum SmartReplyMode { suggest, auto }

enum SmartReplyBehavior { off, fixed, suggest, auto }

typedef ReplyCoordinator =
    Future<Map<String, dynamic>> Function(
      String action, {
      int? chat,
      int? topic,
      int? message,
      String? purpose,
      int? version,
    });

class SmartReplySuggestion {
  SmartReplySuggestion({
    required this.chatId,
    required this.replyText,
    required this.replyToMessageId,
    required this.at,
    required this.accountSlot,
    required this.clientId,
    this.topic,
    this.source,
    required this.generation,
  });

  final int chatId;
  final String replyText;
  final int replyToMessageId;
  final DateTime at;
  final int accountSlot;
  final int clientId;
  final int? topic;
  final Evidence? source;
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
    this.coordinate = ExecutionDevice.request,
  }) : _prefs = prefs,
       _summary = summary,
       _knowledgeBase = knowledgeBase,
       _runtime = runtime ?? _TdSmartReplyRuntime() {
    bindAccountScope(prefs, () {
      _invalidateWork();
      _enabled = _prefs.getBool(accountScope.key(_enabledKey)) ?? false;
      _mode =
          _prefs.getString(accountScope.key(_modeKey)) ==
              SmartReplyMode.auto.name
          ? SmartReplyMode.auto
          : SmartReplyMode.suggest;
      _loadedSlot = accountScope.slot;
      _tone = _prefs.getString(accountScope.key(_toneKey)) ?? '';
      _loadChatPrefs();
    }, scope: scope);
    _enabled = _prefs.getBool(accountScope.key(_enabledKey)) ?? false;
    _tone = _prefs.getString(accountScope.key(_toneKey)) ?? '';
    _mode =
        _prefs.getString(accountScope.key(_modeKey)) == SmartReplyMode.auto.name
        ? SmartReplyMode.auto
        : SmartReplyMode.suggest;
    _loadedSlot = accountScope.slot;
    _loadChatPrefs();
    _lastAiConfiguration = _aiConfiguration;
    _knowledgeBase.addListener(_invalidateWork);
    _summary.addListener(_onAiConfigurationChanged);
  }

  static const _enabledKey = 'ai.personal.reply';
  static const _toneKey = 'ai.smartReply.tone';
  static const _modeKey = 'ai.personal.mode';
  static const _chatPrefsKey = 'ai.smartReply.chatPrefs.v1';
  static const cooldown = Duration(seconds: 45);
  static const maxInFlight = 2;

  final SharedPreferences _prefs;
  final SummaryController _summary;
  final KnowledgeBaseStore _knowledgeBase;
  final SmartReplyRuntime _runtime;
  final Future<String> Function(String target, List<String> context)?
  replyGenerator;
  final ReplyCoordinator coordinate;
  Future<bool> _verifyTarget(
    Evidence source,
    int client, {
    _ReplyOwner? checkRecipient,
  }) async {
    final args = {'chat_id': source.chat, 'message_id': source.id};
    final raw = await _runtime.query({'@type': 'getMessage', ...args}, client);
    final message = TDParse.message(raw);
    if (message == null ||
        source.check(raw, message) != null ||
        raw.int64('chat_id') != source.chat ||
        raw.obj('sender_id')?.int64('user_id') != source.author ||
        message.isOutgoing ||
        !fresh(message.date) ||
        (topicOf(raw) ?? 0) != (source.topic ?? 0))
      return false;
    // The author can edit a mention or reply target without changing the
    // visible text. Recheck the current entities before sending.
    if (checkRecipient != null &&
        !await _directed(raw, checkRecipient, source.chat))
      return false;
    final props = await _runtime.query({
      '@type': 'getMessageProperties',
      ...args,
    }, client);
    return props.boolean('can_be_copied') == true;
  }

  Future<bool> suggestionCurrent(
    SmartReplySuggestion suggestion,
    ChatMessage message,
  ) async {
    final source = suggestion.source;
    bool current() =>
        !_disposed &&
        _generation == suggestion.generation &&
        _runtime.owns(suggestion.accountSlot, suggestion.clientId) &&
        suggestionsFor(suggestion.chatId).contains(suggestion) &&
        fresh(message.date);
    if (source == null || !current() || sourceDigest(message) != source.digest)
      return false;
    try {
      if (!await _verifyTarget(source, suggestion.clientId) || !current())
        return false;

      return current();
    } catch (_) {
      return false;
    }
  }

  final _pending = <_ReplyScope, _ReplyBurst>{};
  int _generation = 0;
  bool _disposed = false;
  StreamSubscription<int>? _accountChanges;

  late bool _enabled;
  late int _loadedSlot;
  late String _tone;
  late SmartReplyMode _mode;

  /// chatId → explicit preference. Missing key = default ON when master is enabled.
  final Map<int, bool> _chatPrefs = {};

  StreamSubscription<TdScopedUpdate>? _subscription;
  bool _started = false;

  final Map<int, _ChatGateCache> _gateCache = {};
  final Set<String> _handledMessageIds = {};
  final Map<_ReplyScope, DateTime> _lastReplyAt = {};
  final Map<_ReplyScope, Object> _busyChats = {};
  int _inFlight = 0;
  final Map<int, List<SmartReplySuggestion>> _suggestions = {};
  final _expiry = <SmartReplySuggestion, Timer>{};
  final _issues = <int, String>{};
  String? issueFor(int chat) => _issues[chat];
  bool generatingFor(int chat) => _issues[chat] == 'generating';
  void dismissIssue(int chat) {
    if (!const {'checking', 'generating', 'sending'}.contains(issueFor(chat))) {
      _setIssue(chat, null);
    }
  }

  void _setIssue(int chat, String? value) {
    if (!integrated || _disposed || _issues[chat] == value) return;
    if (chat < 0 && value != null) {
      aiStep(switch (value) {
        'checking' => AiStep.checking,
        'generating' => AiStep.generating,
        'excluded' => AiStep.excluded,
        'auth' => AiStep.account,
        'model_not_found' || 'not_configured' => AiStep.missingModel,
        'timeout' => AiStep.modelTimeout,
        'network' => AiStep.network,
        'quota' || 'rate_limited' => AiStep.limited,
        'server' => AiStep.server,
        'empty' => AiStep.emptyReply,
        _ => AiStep.failed,
      });
    }
    if (value == null) {
      _issues.remove(chat);
    } else {
      _issues[chat] = value;
    }
    notifyListeners();
  }

  void dismissSuggestion(SmartReplySuggestion suggestion) {
    _expiry.remove(suggestion)?.cancel();
    final rows = _suggestions[suggestion.chatId];
    if (rows == null || !rows.remove(suggestion)) return;
    if (rows.isEmpty) _suggestions.remove(suggestion.chatId);
    notifyListeners();
  }

  late (bool, String, String, String) _lastAiConfiguration;
  (bool, String, String, String) get _aiConfiguration => (
    integrated ? _summary.aiRequestsPaused : _summary.isConfigured,
    integrated
        ? '${_summary.telegram.revision}:${_summary.manualEnabled}'
        : _summary.baseUrl,
    _summary.model,
    _summary.effectiveApiKey,
  );

  void _onAiConfigurationChanged() {
    final next = _aiConfiguration;
    if (next == _lastAiConfiguration) return;
    if (_enabled &&
        _lastAiConfiguration.$4.isNotEmpty &&
        (next.$2 != _lastAiConfiguration.$2 ||
            next.$3 != _lastAiConfiguration.$3 ||
            next.$4 != _lastAiConfiguration.$4) &&
        _loadedSlot == accountScope.slot) {
      _enabled = false;
      _prefs.setBool(accountScope.key(_enabledKey), false);
    }
    _lastAiConfiguration = next;
    _invalidateWork();
  }

  bool get available => _summary.automaticTelegramAllowed;

  bool get integrated => _summary.integrated;
  bool get enabled => available && (integrated || _enabled);
  SmartReplyBehavior behaviorFor(int chat) {
    if (!integrated)
      return isChatEnabled(chat) ? behavior : SmartReplyBehavior.off;
    final data = _summary.telegram.values;
    final legacy = data['replyRevisions'];
    if (legacy is Map && legacy.containsKey('$chat'))
      return SmartReplyBehavior.off;
    final rules = data['rules'];
    if (rules is! Map) return SmartReplyBehavior.off;
    return SmartReplyBehavior.values
            .where((e) => e.name == rules['$chat'])
            .firstOrNull ??
        SmartReplyBehavior.off;
  }

  String fixedText(int chat) {
    final map = _summary.telegram.values['fixedTexts'];
    return map is Map && map['$chat'] is String ? map['$chat'] as String : '';
  }

  bool _runs(int chat) {
    if (integrated &&
        behaviorFor(chat) == SmartReplyBehavior.auto &&
        _summary.telegram.deviceVersion == null)
      return false;
    if (integrated && behaviorFor(chat) == SmartReplyBehavior.fixed) {
      return !_summary.aiRequestsPaused &&
          _summary.telegram.deviceVersion != null &&
          fixedText(chat).isNotEmpty;
    }
    return enabled && _summary.isConfigured && isChatEnabled(chat);
  }

  Set<String> documentsFor(int chat) {
    final docs = _summary.telegram.values['knowledge'];
    final list = docs is Map ? docs['$chat'] : null;
    return list is List ? list.whereType<String>().toSet() : <String>{};
  }

  Future<void> setBehavior(
    int chat,
    SmartReplyBehavior mode, {
    Set<String> documents = const {},
    String fixed = "",
  }) async {
    final t = _summary.telegram;
    final rules = Map<String, dynamic>.from(t.values['rules'] as Map? ?? {});
    if (mode == SmartReplyBehavior.off) {
      rules.remove('$chat');
    } else {
      rules['$chat'] = mode.name;
    }
    final knowledge = Map<String, dynamic>.from(
      t.values['knowledge'] as Map? ?? {},
    );
    if (mode == SmartReplyBehavior.off) {
      knowledge.remove('$chat');
    } else {
      knowledge['$chat'] = documents.toList();
    }
    final texts = Map<String, dynamic>.from(
      t.values['fixedTexts'] as Map? ?? {},
    );
    if (mode == SmartReplyBehavior.fixed) {
      final text = fixed.trim();
      if (text.isEmpty ||
          text.length > 500 ||
          AiSafety.isSensitive(text) ||
          KeywordBlocker.shared.matches(text))
        throw ArgumentError('invalid_fixed_text');
      texts['$chat'] = text;
      knowledge.remove('$chat');
    } else {
      texts.remove('$chat');
    }
    // Previous versions bound model rules to an expiring group of authors.
    // A broader mode must be chosen in this chat before sending anything.
    final legacy = Map<String, dynamic>.from(
      t.values['replyRevisions'] as Map? ?? {},
    )..remove('$chat');
    await t.write({
      'replyRevisions': legacy.isEmpty ? null : legacy,
      'rules': rules,
      'knowledge': knowledge,
      'fixedTexts': texts,
      if (mode == SmartReplyBehavior.auto || mode == SmartReplyBehavior.suggest)
        'auto': true,
    });
  }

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
    _prefs.setBool(accountScope.key(_enabledKey), _enabled);
    _prefs.setString(accountScope.key(_modeKey), _mode.name);
    _invalidateWork();
  }

  set enabled(bool value) {
    if (_enabled == value) return;
    _enabled = value;
    _invalidateWork();
    _prefs.setBool(accountScope.key(_enabledKey), value);
    notifyListeners();
  }

  set tone(String value) {
    if (_tone == value) return;
    _tone = value;
    _prefs.setString(accountScope.key(_toneKey), value);
    _invalidateWork();
    notifyListeners();
  }

  set mode(SmartReplyMode value) {
    if (_mode == value) return;
    _mode = value;
    _invalidateWork();
    _prefs.setString(accountScope.key(_modeKey), value.name);
    notifyListeners();
  }

  List<SmartReplySuggestion> suggestionsFor(int chatId) =>
      _suggestions[chatId] ?? const [];

  void clearSuggestions(int chatId) {
    final removed = _suggestions.remove(chatId);
    if (removed == null) return;
    for (final row in removed) {
      _expiry.remove(row)?.cancel();
    }
    notifyListeners();
  }

  /// Sends a suggestion the user tapped and clears the strip.
  Future<bool> sendSuggestion(SmartReplySuggestion suggestion) async {
    final owner = (
      slot: suggestion.accountSlot,
      clientId: suggestion.clientId,
      generation: suggestion.generation,
    );
    if (integrated || !_owns(owner) || !enabled) return false;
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
      _lastReplyAt[(chat: suggestion.chatId, topic: 0)] = DateTime.now();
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
  bool isChatEnabled(int chatId) => integrated
      ? behaviorFor(chatId) != SmartReplyBehavior.off
      : _chatPrefs[chatId] != false;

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
    aiStep(AiStep.started);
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
    _knowledgeBase.removeListener(_invalidateWork);
    _summary.removeListener(_onAiConfigurationChanged);
    stop();
    super.dispose();
  }

  void _invalidateWork() {
    if (_busyChats.isNotEmpty || _pending.isNotEmpty || _suggestions.isNotEmpty)
      aiStep(AiStep.invalidated);
    _generation++;
    for (final timer in _expiry.values) {
      timer.cancel();
    }
    _expiry.clear();
    _issues.clear();
    _suggestions.clear();
    _gateCache.clear();
    _handledMessageIds.clear();
    _lastReplyAt.clear();
    for (final burst in _pending.values) {
      burst.timer?.cancel();
    }
    _pending.clear();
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
    final raw = update.obj('message');
    if (raw == null) return;
    final chatId = raw.int64('chat_id');
    if (chatId == null) return;
    if (!_runs(chatId)) {
      if (chatId < 0 && isChatEnabled(chatId)) aiStep(AiStep.disabled);
      return;
    }
    if (chatId < 0) aiStep(AiStep.configuredGroup);
    final scope = (chat: chatId, topic: topicOf(raw) ?? 0);
    if (raw.boolean('is_outgoing') == true) {
      if (chatId < 0) aiStep(AiStep.outgoing);
      if (integrated) {
        _pending.remove(scope)?.timer?.cancel();
        _busyChats.remove(scope);
        _setIssue(chatId, null);
        // A user's own group post is exactly what another member may reply
        // to next. Only successful automatic sends start the group cooldown.
        if (chatId > 0) _lastReplyAt[scope] = DateTime.now();
        for (final suggestion in suggestionsFor(chatId).toList()) {
          if ((suggestion.topic ?? 0) == scope.topic)
            dismissSuggestion(suggestion);
        }
      } else {
        clearSuggestions(chatId);
      }
      return;
    }
    if (integrated) {
      if (!fresh(raw.integer('date') ?? 0)) {
        if (chatId < 0) aiStep(AiStep.stale);
        return;
      }
      // Plain group chatter must never displace a pending mention.
      if (chatId < 0 && raw.obj('reply_to') == null) {
        final content = raw.obj('content');
        final text = content?.obj('text') ?? content?.obj('caption');
        if (text
                ?.objects('entities')
                ?.any(
                  (e) => const {
                    'textEntityTypeMention',
                    'textEntityTypeMentionName',
                  }.contains(e.obj('type')?.type),
                ) !=
            true) {
          aiStep(AiStep.other);
          return;
        }
      }
      if (chatId < 0) aiStep(AiStep.candidate);
      // Keep group candidates until TDLib has confirmed the addressee.
      // Another member's mention or reply must not reset the group's timer.
      final burst = _pending.putIfAbsent(scope, _ReplyBurst.new);
      if (chatId > 0) {
        burst.timer?.cancel();
        burst.timer = null;
        burst.candidates.clear();
      }
      if (burst.candidates.length == 16) burst.candidates.removeAt(0);
      burst.candidates.add(raw);
      burst.timer ??= Timer(const Duration(milliseconds: 850), () {
        unawaited(_dispatch(scope, burst));
      });
      return;
    }
    unawaited(_handleNewMessage(raw));
  }

  Future<void> _dispatch(_ReplyScope scope, _ReplyBurst burst) async {
    final owner = (
      slot: _runtime.slot,
      clientId: _runtime.clientId,
      generation: _generation,
    );
    bool current() =>
        identical(_pending[scope], burst) && _owns(owner) && _runs(scope.chat);
    try {
      while (current() && burst.candidates.isNotEmpty) {
        final raw = burst.candidates.removeLast();
        if (scope.chat < 0) {
          if (_handledMessageIds.contains('${scope.chat}:${raw.int64('id')}')) {
            continue;
          }
          try {
            if (!await _directed(raw, owner, scope.chat)) continue;
          } catch (_) {
            if (current()) _setIssue(scope.chat, 'source');
            continue;
          }
          if (!current()) return;
        }
        _pending.remove(scope);
        await _handleNewMessage(raw, directed: scope.chat < 0);
        return;
      }
    } finally {
      if (identical(_pending[scope], burst)) _pending.remove(scope);
    }
  }

  Future<void> _handleNewMessage(
    Map<String, dynamic> raw, {
    bool directed = false,
  }) async {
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
    final topic = topicOf(raw);
    final scope = (chat: chatId, topic: integrated ? topic ?? 0 : 0);
    final last = _lastReplyAt[scope];
    final fixed = integrated && behaviorFor(chatId) == SmartReplyBehavior.fixed;
    final suggestOnly =
        integrated && behaviorFor(chatId) == SmartReplyBehavior.suggest;
    final purpose = fixed ? 'fixed' : 'chat_reply';
    final interval = fixed ? const Duration(minutes: 10) : cooldown;
    if (last != null && DateTime.now().difference(last) < interval) {
      if (directed) _setIssue(chatId, fixed ? 'fixed_cooldown' : 'cooldown');
      return;
    }
    if (_busyChats.containsKey(scope) || _inFlight >= maxInFlight) {
      aiStep(AiStep.busy);
      if (directed && issueFor(chatId) == null) _setIssue(chatId, 'busy');
      return;
    }
    final source = Evidence.live(chatId, topic, '', message);
    if (integrated &&
        (!liveAiEligible(message) ||
            !fresh(message.date) ||
            raw['forward_info'] != null ||
            (raw.int64('via_bot_user_id') ?? 0) != 0 ||
            AiSafety.isSensitive(bodyOf(message)))) {
      _setIssue(chatId, 'excluded');
      return;
    }
    final target = integrated
        ? bodyOf(message)
        : summaryLineForMessage(message).trim();
    if (target.isEmpty ||
        target.startsWith('[') ||
        KeywordBlocker.shared.matches(target)) {
      if (directed) _setIssue(chatId, 'excluded');
      return;
    }
    // Reserve both resources before the first await. Old tasks retain their
    // capacity until they finish, even when an account switch invalidates them.
    final token = Object();
    _busyChats[scope] = token;
    _inFlight++;
    _handledMessageIds.add(key);
    if (_handledMessageIds.length > 400)
      _handledMessageIds.remove(_handledMessageIds.first);
    var stage = 'device';
    try {
      bool valid() =>
          _owns(owner) &&
          _runs(chatId) &&
          identical(_busyChats[scope], token) &&
          (!integrated ||
              (fresh(message.date) &&
                  source.autoDeleteAt?.isAfter(DateTime.now()) != false));
      int? version;
      if (integrated) {
        if ((!directed && !await _directed(raw, owner, chatId)) || !valid())
          return;
        _setIssue(chatId, 'checking');
        if (!suggestOnly) {
          final claim = await coordinate(
            'claim',
            chat: chatId,
            topic: topic,
            message: message.id,
            purpose: purpose,
            version: _summary.telegram.deviceVersion,
          );
          version = claim['version'] as int;
          if (version != _summary.telegram.deviceVersion || !valid()) return;
        }
        if (!fixed &&
            (!await _verifyTarget(source, owner.clientId) || !valid())) {
          if (valid()) _setIssue(chatId, 'source');
          return;
        }
      }
      stage = 'model';
      String reply;
      if (fixed) {
        reply = fixedText(chatId);
      } else {
        final gate = integrated
            ? _ChatGateCache(eligible: true, title: '', at: DateTime.now())
            : await _resolveGate(chatId, owner);
        if (!_owns(owner) || !gate.eligible) return;
        final contextLines = integrated
            ? <String>[]
            : await _recentContext(chatId, excludeId: message.id, owner: owner);
        if (!_owns(owner)) return;
        final kb = await _knowledgeBase.buildContextSnippet(
          target,
          include: integrated ? documentsFor(chatId) : null,
        );
        if (!valid() || AiSafety.isSensitive(kb) || AiSafety.isSensitive(_tone))
          return;

        _setIssue(chatId, 'generating');
        reply = replyGenerator != null
            ? await replyGenerator!(target, contextLines)
            : await SmartReplyApi.generate(
                controller: _summary,
                languageCode: summaryUiLanguageCode(),
                targetMessage: target,
                contextLines: contextLines,
                chatTitle: gate.title,
                senderName: integrated ? '' : message.senderName,
                customTone: _tone,
                knowledgeSnippet: kb,
              );
      }
      if (!valid() || !isChatEnabled(chatId)) return;
      if (fixed) {
        final current = await _query(owner, {
          '@type': 'getMessage',
          'chat_id': chatId,
          'message_id': message.id,
        });
        final latest = TDParse.message(current);
        if (!valid() ||
            latest == null ||
            !liveAiEligible(latest) ||
            current.int64('chat_id') != chatId ||
            latest.isOutgoing ||
            sourceDigest(latest) != source.digest ||
            topicOf(current) != topic ||
            current['forward_info'] != null ||
            current.obj('sender_id')?.int64('user_id') !=
                raw.obj('sender_id')?.int64('user_id') ||
            !await _directed(current, owner, chatId) ||
            !valid())
          return;
      }
      if (integrated &&
          !fixed &&
          (!await _verifyTarget(
                source,
                owner.clientId,
                checkRecipient: owner,
              ) ||
              !valid()))
        return;
      final text = reply.trim();
      if (text.isEmpty) return;
      if (integrated &&
          (text.length > 3000 ||
              AiSafety.isSensitive(text) ||
              KeywordBlocker.shared.matches(text)))
        return;
      if (behaviorFor(chatId) == SmartReplyBehavior.suggest) {
        final list = [
          ..._suggestions[chatId] ?? const <SmartReplySuggestion>[],
        ];
        list.add(
          SmartReplySuggestion(
            chatId: chatId,
            topic: topic,
            replyText: text,
            source: source,
            replyToMessageId: message.id,
            at: DateTime.now(),
            accountSlot: owner.slot,
            clientId: owner.clientId,
            generation: owner.generation,
          ),
        );
        if (integrated) {
          // A new suggestion supersedes only the same topic. Expiry matches
          // the source freshness check used by the composer.
          final suggestion = list.last;
          list.removeWhere((old) {
            if (old == suggestion || old.topic != topic) return false;
            _expiry.remove(old)?.cancel();
            return true;
          });
          final freshness = DateTime.fromMillisecondsSinceEpoch(
            (message.date + 120) * 1000,
          );
          final expiry = source.autoDeleteAt;
          final until = expiry != null && expiry.isBefore(freshness)
              ? expiry
              : freshness;
          _expiry[suggestion] = Timer(
            until.difference(DateTime.now()),
            () => dismissSuggestion(suggestion),
          );
          _lastReplyAt[scope] = DateTime.now();
          _issues.remove(chatId);
        }
        if (list.length > 3) _expiry.remove(list.removeAt(0))?.cancel();
        _suggestions[chatId] = list;
        if (chatId < 0) aiStep(AiStep.ready);
        notifyListeners();
        return;
      }
      if (integrated) {
        stage = 'device';
        await coordinate(
          'send',
          chat: chatId,
          topic: topic,
          message: message.id,
          purpose: purpose,
          version: version,
        );
        if (!valid()) return;
      }
      _setIssue(chatId, 'sending');
      stage = 'delivery';
      final sent = await _query(owner, {
        '@type': 'sendMessage',
        if (integrated && raw.obj('topic_id') != null)
          'topic_id': raw.obj('topic_id'),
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
      if (sent.type == 'error') throw StateError('delivery_failed');
      if (_owns(owner)) {
        _lastReplyAt[scope] = DateTime.now();
        if (_issues.remove(chatId) != null) notifyListeners();
      }
    } catch (e) {
      if (_owns(owner)) {
        _handledMessageIds.remove(key);
        if (integrated && identical(_busyChats[scope], token)) {
          // Never persist or display upstream exception text or chat content.
          _setIssue(chatId, e is AiCompletionsException ? e.message : stage);
        }
      }
      debugPrint('SmartReply failed: ${e.runtimeType}');
    } finally {
      if (identical(_busyChats[scope], token)) {
        _busyChats.remove(scope);
        if (const {
          'checking',
          'generating',
          'sending',
        }.contains(issueFor(chatId))) {
          _setIssue(chatId, 'excluded');
        }
      }
      _inFlight--;
    }
  }

  static bool fresh(int date) {
    final age = DateTime.now().millisecondsSinceEpoch ~/ 1000 - date;
    return age >= -5 && age < 120;
  }

  static bool mentioned(
    Map<String, dynamic> formatted,
    int me,
    Set<String> handles,
  ) {
    final text = formatted.str('text') ?? '';
    for (final entity
        in formatted.objects('entities') ?? <Map<String, dynamic>>[]) {
      final type = entity.obj('type');
      final start = entity.integer('offset') ?? -1,
          length = entity.integer('length') ?? 0;
      if (start < 0 || length < 1 || start + length > text.length) continue;
      if (type?.type == 'textEntityTypeMentionName' &&
          type?.int64('user_id') == me)
        return true;
      if (type?.type == 'textEntityTypeMention' &&
          handles.contains(text.substring(start, start + length).toLowerCase()))
        return true;
    }
    return false;
  }

  Future<bool> _directed(
    Map<String, dynamic> raw,
    _ReplyOwner owner,
    int chatId,
  ) async {
    final sender = raw.obj('sender_id')?.int64('user_id');
    bool reject(AiStep step) {
      if (chatId < 0) aiStep(step);
      return false;
    }

    if (sender == null || sender <= 0) return reject(AiStep.noSender);
    final chat = await _query(owner, {'@type': 'getChat', 'chat_id': chatId});
    final type = chat.obj('type');
    if (chat.boolean('has_protected_content') == true) {
      if (_owns(owner)) _setIssue(chatId, 'protected');
      return reject(AiStep.protectedChat);
    }
    if (type == null) return reject(AiStep.notGroup);
    final self = await _query(owner, {'@type': 'getMe'});
    final me = self.int64('id');
    if (me == null || sender == me) return reject(AiStep.self);
    final user = await _query(owner, {'@type': 'getUser', 'user_id': sender});
    if (user.obj('type')?.type != 'userTypeRegular')
      return reject(AiStep.nonUser);
    if (type.type == 'chatTypePrivate') return type.int64('user_id') == sender;
    if (type.type != 'chatTypeBasicGroup' &&
        !(type.type == 'chatTypeSupergroup' &&
            type.boolean('is_channel') == false))
      return reject(AiStep.notGroup);
    final names = self.obj('usernames')?['active_usernames'];
    final content = raw.obj('content');
    final text = content?.obj('text') ?? content?.obj('caption');
    if (text != null &&
        mentioned(text, me, {
          if (names is List)
            for (final n in names) '@$n'.toLowerCase(),
        })) {
      aiStep(AiStep.mention);
      return true;
    }
    final reply = raw.obj('reply_to');
    if (reply == null ||
        reply.type != 'messageReplyToMessage' ||
        ![0, chatId].contains(reply.int64('chat_id') ?? 0))
      return reject(AiStep.noMatch);
    final original = await _query(owner, {
      '@type': 'getMessage',
      'chat_id': chatId,
      'message_id': reply.int64('message_id'),
    });
    final replyTopic = topicOf(raw) ?? 0;
    final originalTopic = topicOf(original) ?? 0;
    // The first reply creates a thread. Its root has no thread ID yet.
    final startsThread =
        raw.obj('topic_id')?.type == 'messageTopicThread' &&
        originalTopic == 0 &&
        replyTopic == original.int64('id');
    final mine =
        original.int64('chat_id') == chatId &&
        original.int64('id') == reply.int64('message_id') &&
        original.obj('sender_id')?.int64('user_id') == me;
    if (!mine) return reject(AiStep.noMatch);
    if (originalTopic != replyTopic && !startsThread)
      return reject(AiStep.differentThread);
    aiStep(AiStep.reply);
    return true;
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
