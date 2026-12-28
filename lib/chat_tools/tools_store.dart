import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../ai/ai_safety.dart';
import '../auth/local_account_scope.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';

/// Per-feature build switches. None of them can restore a service credential.
abstract final class ToolFlags {
  static const organize = bool.fromEnvironment(
    'NAVO_CHAT_ORGANIZE',
    defaultValue: true,
  );
  static const memory = bool.fromEnvironment(
    'NAVO_CHAT_MEMORY',
    defaultValue: true,
  );
  static const map = bool.fromEnvironment('NAVO_CHAT_MAP', defaultValue: true);
  static const radar = bool.fromEnvironment(
    'NAVO_CHAT_RADAR',
    defaultValue: true,
  );
  static const skills =
      organize && bool.fromEnvironment('NAVO_CHAT_SKILLS', defaultValue: true);
}

typedef Json = Map<String, dynamic>;

enum LayoutKind { list, time, table, links, poll }

enum NoteKind { note, mine, waiting }

/// Only presentation parameters travel between accounts. No expressions or code.
class Recipe {
  const Recipe(
    this.name,
    this.layout, {
    this.reverse = false,
    this.author = false,
    this.filter = '',
    this.ai = false,
  });
  final String name, filter;
  final LayoutKind layout;
  final bool reverse, author, ai;
  Json toJson() => {
    'v': 1,
    'name': name,
    'layout': layout.name,
    'reverse': reverse,
    'author': author,
    'filter': filter,
    'ai': ai,
  };
  static Recipe parse(String raw) {
    if (raw.length > 4096) throw const FormatException();
    final m = jsonDecode(raw) as Json;
    if (m['v'] is! int ||
        m['v'] != 1 ||
        m['name'] is! String ||
        m['layout'] is! String ||
        (m.containsKey('filter') && m['filter'] is! String) ||
        [
          'reverse',
          'author',
          'ai',
        ].any((key) => m.containsKey(key) && m[key] is! bool) ||
        m.keys.any(
          (k) => !const {
            'v',
            'name',
            'layout',
            'reverse',
            'author',
            'filter',
            'ai',
          }.contains(k),
        )) {
      throw const FormatException();
    }
    final name = (m['name'] as String).trim(),
        filter = ((m['filter'] ?? '') as String).trim();
    if (AiSafety.isSensitive("$name $filter") ||
        name.isEmpty ||
        name.length > 48 ||
        filter.length > 48 ||
        RegExp(
          r'[\x00-\x1f\u202a-\u202e\u2066-\u2069]|://|\bsk-|nvapi-|bearer |api.?key|[a-zA-Z0-9_-]{28,}',
          caseSensitive: false,
        ).hasMatch('$name $filter')) {
      throw const FormatException();
    }
    return Recipe(
      name,
      LayoutKind.values.byName(m['layout']),
      reverse: m['reverse'] ?? false,
      author: m['author'] ?? false,
      filter: filter,
      ai: m['ai'] ?? false,
    );
  }
}

String clip(String s, int n) =>
    s.length <= n ? s : String.fromCharCodes(s.runes.take(n));
String bodyOf(ChatMessage m) => (m.mediaCaption ?? m.text).trim();
bool eligible(ChatMessage m) =>
    m.id > 0 &&
    !m.isOneTimeNote &&
    !m.isService &&
    !m.isSending &&
    !m.isFailed &&
    !m.restrictedForTools;
String sourceKey(int chat, int id) => '$chat:$id';
int? topicOf(Json m) {
  final t = m.obj('topic_id');
  return t?.integer('forum_topic_id') ??
      t?.integer('message_thread_id') ??
      m.integer('message_thread_id');
}

Json source(ChatMessage m, int chat, String title, int? topic) => {
  'chat': chat,
  'id': m.id,
  'title': title,
  'date': m.date,
  'topic': topic ?? m.forumTopicId,
  'text': clip(bodyOf(m), 600),
  if (bodyOf(m).runes.length > 600) 'excerpt': true,
  'out': m.isOutgoing,
};
final linkPattern = RegExp(r'https?://[^\s<>"，。]+', caseSensitive: false);
String groupKey(String text) {
  final link = linkPattern.firstMatch(text)?.group(0);
  final u = link == null ? null : Uri.tryParse(link);
  if (u != null && u.host.isNotEmpty) {
    final keys =
        u.queryParameters.keys
            .where((k) => !k.startsWith('utm_') && k != 'fbclid')
            .toList()
          ..sort();
    return u
        .replace(
          fragment: '',
          queryParameters: {for (final k in keys) k: u.queryParameters[k]},
        )
        .toString();
  }
  return text.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();
}

double? priceCap(String raw) {
  final v = raw.trim();
  if (!RegExp(r'^(?:\d+|\d{1,3}(?:,\d{3})+)(?:\.\d{1,2})?$').hasMatch(v)) {
    return null;
  }
  final n = double.tryParse(v.replaceAll(',', ''));
  return n != null && n.isFinite && n > 0 ? n : null;
}

bool matchesRule(Json rule, String text) {
  if (rule['paused'] == true ||
      !text.toLowerCase().contains((rule['word'] as String).toLowerCase())) {
    return false;
  }
  final cap = rule['cap'] as num?;
  if (cap == null) return true;
  if (RegExp(
    r"日元|日圓|日币|JPY|USD|美元|美金|港元|港币|HKD|欧元|EUR",
    caseSensitive: false,
  ).hasMatch(text)) {
    return false;
  }
  final prices = RegExp(
    r'(?:[¥￥]|CNY|RMB)\s*(\d+(?:,\d{3})*(?:\.\d+)?)|(\d+(?:,\d{3})*(?:\.\d+)?)\s*(?:元|人民币|CNY|RMB)',
    caseSensitive: false,
  );
  return prices
      .allMatches(text)
      .any((m) => double.parse((m[1] ?? m[2]!).replaceAll(',', '')) < cap);
}

/// A row contributes only explicit quantities. Use integer cents for prices.
({int? count, int? cents}) quantities(String text) {
  final people = RegExp(
    r'(?:^|[^\d.,\-−])(\d{1,4})\s*(?:人(?!民)|位|名|people\b|persons?\b|名様)',
    caseSensitive: false,
  ).allMatches(text);
  final money = RegExp(
    r'(?:[¥￥]|CNY|RMB)\s*(\d+(?:,\d{3})*(?:\.\d{1,2})?)(?![\d.,])|(?:^|[^\d.,\-−])(\d+(?:,\d{3})*(?:\.\d{1,2})?)\s*(?:元|人民币|CNY|RMB)',
    caseSensitive: false,
  ).allMatches(text);
  int? cents;
  if (money.length == 1 &&
      !RegExp(
        r'[-−]\s*(?:[¥￥]|CNY|RMB)|退款|退回|refund',
        caseSensitive: false,
      ).hasMatch(text) &&
      !RegExp(
        r'日元|日圓|日币|JPY|USD|美元|港元|HKD|欧元|EUR',
        caseSensitive: false,
      ).hasMatch(text)) {
    final parts = (money.single[1] ?? money.single[2]!)
        .replaceAll(',', '')
        .split('.');
    final whole = int.tryParse(parts.first);
    if (whole != null && whole <= 100000000) {
      cents =
          whole * 100 +
          (parts.length == 2 ? int.parse(parts.last.padRight(2, '0')) : 0);
    }
  }
  return (
    count: people.length == 1 ? int.parse(people.single[1]!) : null,
    cents: cents,
  );
}

class ToolsStore extends ChangeNotifier
    with AccountScopedLocalData, WidgetsBindingObserver {
  ToolsStore._();
  static final shared = ToolsStore._();
  @visibleForTesting
  ToolsStore.test(SharedPreferences prefs, LocalAccountScope scope) {
    _prefs = prefs;
    bindAccountScope(prefs, _load, scope: scope);
    _load();
  }
  static const prefix = 'chat.tools.v1';
  late SharedPreferences _prefs;
  final notes = <String, Json>{},
      rules = <String, Json>{},
      hits = <String, Json>{},
      recipes = <String, Json>{};
  final answers = <String, String>{};
  // Edits and deletions cancel pending local matches for this message.
  final _pending = <String, Object>{};

  Timer? _saveTimer;
  int epoch = 0, checked = 0;
  StreamSubscription<TdScopedUpdate>? _sub;
  void initialize(SharedPreferences prefs) {
    _prefs = prefs;
    bindAccountScope(prefs, _load, scope: LocalAccountScope.shared);
    _load();
    WidgetsBinding.instance.addObserver(this);
    _sub ??= TdClient.shared
        .subscribeAll(
          types: const {
            'updateNewMessage',
            'updateMessageContent',
            'updateDeleteMessages',
            'updateChatHasProtectedContent',
            'updateAuthorizationState',
          },
        )
        .listen(_event);
  }

  void _load() {
    epoch++;
    _pending.clear();
    answers.clear();
    _saveTimer?.cancel();
    for (final map in [notes, rules, hits, recipes]) {
      map.clear();
    }
    checked = 0;
    try {
      final data =
          jsonDecode(_prefs.getString(accountScope.key(prefix)) ?? '{}')
              as Json;
      for (final e in {
        'notes': notes,
        'rules': rules,
        'hits': hits,
        'recipes': recipes,
      }.entries) {
        e.value.addAll(Map<String, Json>.from(data[e.key] ?? {}));
      }
      checked = data['checked'] ?? 0;
      recipes.removeWhere((k, r) {
        try {
          return Recipe.parse(jsonEncode(r)).name != k;
        } catch (_) {
          return true;
        }
      });
    } catch (_) {}
    _prune();
    if (rules.isNotEmpty && identical(this, shared)) Future.microtask(refresh);
  }

  void _prune() {
    final cutoff = DateTime.now().millisecondsSinceEpoch ~/ 1000 - 30 * 86400;
    hits.removeWhere((_, v) => v['date'] < cutoff);
    if (hits.length > 300) {
      final order = hits.keys.toList()
        ..sort((a, b) => (hits[a]!['date'] as int).compareTo(hits[b]!['date']));
      for (final k in order.take(order.length - 300)) {
        hits.remove(k);
      }
    }
  }

  void save({bool batch = false}) {
    if (batch && _saveTimer?.isActive == true) return;
    _saveTimer?.cancel();
    if (batch) {
      _saveTimer = Timer(const Duration(milliseconds: 350), save);
      return;
    }
    _prune();
    _prefs.setString(
      accountScope.key(prefix),
      jsonEncode({
        'notes': notes,
        'rules': rules,
        'hits': hits,
        'recipes': recipes,
        'checked': checked,
      }),
    );
    notifyListeners();
  }

  void changeRule(String id, Json? rule, {bool batch = false}) {
    final previous = rules[id];
    if (previous != null &&
        rule != null &&
        previous['chat'] == rule['chat'] &&
        previous['word'].toString().toLowerCase() ==
            rule['word'].toString().toLowerCase() &&
        previous['cap'] == rule['cap']) {
      rules[id] = rule;
      if (!batch) save();
      return;
    }
    rules.remove(id);
    hits.removeWhere((_, v) => v['rule'] == id);
    if (rule != null) rules[id] = rule;
    if (!batch) save();
  }

  void removeSource(int chat, int id) {
    _pending.remove(sourceKey(chat, id));
    final n = notes[sourceKey(chat, id)];
    if (n != null) {
      n['lost'] = true;
      n.remove('pinned');
      n.remove('text');
      if (n['manual'] != true) n.remove('note');
    }
    hits.removeWhere((_, v) => v['chat'] == chat && v['id'] == id);
    answers.removeWhere((k, _) => k.contains('[$chat,$id]'));
  }

  void ingest(Json row, {String? fullText}) {
    final key = sourceKey(row['chat'], row['id']);
    for (final e in rules.entries) {
      final rule = e.value;
      if (rule['chat'] != row['chat'] || rule['paused'] == true) continue;
      if (matchesRule(rule, fullText ?? row['text'])) {
        hits['${e.key}:$key'] = {...row, 'rule': e.key};
      } else {
        hits.remove('${e.key}:$key');
      }
    }
  }

  void _event(TdScopedUpdate e) {
    final td = TdClient.shared;
    if (e.slot != accountScope.slot ||
        !td.isClientActiveForSlot(e.slot, e.clientId)) {
      return;
    }
    final u = e.update;
    if (u.type == 'updateAuthorizationState') {
      if (rules.isNotEmpty &&
          u.obj('authorization_state')?.type == 'authorizationStateReady') {
        unawaited(refresh());
      }
      return;
    }
    final raw = u.obj('message');
    final chat = (raw ?? u).integer('chat_id');
    if (chat == null) return;
    final watching =
        ToolFlags.radar &&
        rules.values.any((r) => r['chat'] == chat && r['paused'] != true);
    if (u.type == 'updateNewMessage') {
      if (watching && raw != null) unawaited(_index(raw, e.clientId, epoch));
      return;
    }
    if (u.type == 'updateChatHasProtectedContent' &&
        u['has_protected_content'] == true) {
      revoke(chat);
      return;
    }
    if (u.type != 'updateMessageContent' && u.type != 'updateDeleteMessages') {
      return;
    }
    if (u['from_cache'] == true) return;
    final ids = u['message_ids'] ?? [u['message_id']];
    if (ids is! List) return;
    if (!watching && notes.isEmpty && hits.isEmpty && answers.isEmpty) return;
    final before = hits.length;
    var changed = false;
    for (final id in ids.whereType<int>()) {
      changed |= notes.containsKey(sourceKey(chat, id));
      removeSource(chat, id);
      if (watching && u.type == 'updateMessageContent') {
        unawaited(_refetch(chat, id, e.clientId, epoch));
      }
    }
    if (changed || before != hits.length) save();
  }

  void revoke(int chat) {
    epoch++;
    _pending.clear();
    answers.clear();
    for (final n in notes.values.where((n) => n['chat'] == chat)) {
      removeSource(chat, n['id']);
    }
    hits.removeWhere((_, v) => v['chat'] == chat);
    rules.removeWhere((_, v) => v['chat'] == chat);
    save();
  }

  bool current(int token, int client) =>
      token == epoch &&
      TdClient.shared.isClientActiveForSlot(accountScope.slot, client);
  Future<void> _refetch(int chat, int id, int client, int token) async {
    try {
      final m = await TdClient.shared.queryTo({
        '@type': 'getMessageLocally',
        'chat_id': chat,
        'message_id': id,
      }, client);
      if (current(token, client)) await _index(m, client, token);
    } catch (_) {}
  }

  Future<void> _index(Json raw, int client, int token) async {
    if (!current(token, client)) return;
    final chat = raw.integer('chat_id');
    if (chat == null) return;
    final rule = rules.values
        .where((r) => r['chat'] == chat && r['paused'] != true)
        .firstOrNull;
    if (rule == null) return;
    final id = raw.integer('id');
    if (id == null) return;
    void discard() {
      _pending.remove(sourceKey(chat, id));
      final before = hits.length;
      hits.removeWhere(
        (_, r) =>
            r['chat'] == chat &&
            r['id'] == id &&
            rules[r['rule']]?['paused'] != true,
      );
      if (before != hits.length) save(batch: true);
    }

    final content = raw.obj('content');
    final text =
        (content?.obj('text') ?? content?.obj('caption'))
            ?.str('text')
            ?.trim() ??
        '';
    if (text.isEmpty ||
        !rules.values.any((r) => r['chat'] == chat && matchesRule(r, text))) {
      discard();
      return;
    }
    final m = TDParse.message(raw);
    if (m == null || !eligible(m) || AiSafety.isSensitive(text)) {
      discard();
      return;
    }
    final row = source(m, chat, rule['title'], topicOf(raw));
    final origin = raw.obj('forward_info')?.obj('origin');
    if (origin?['chat_id'] != null && origin?['message_id'] != null) {
      row['origin'] = '${origin!["chat_id"]}:${origin["message_id"]}';
    }
    final key = sourceKey(chat, m.id);
    final request = Object();
    _pending[key] = request;
    final ok = await allowedSource(row, client);
    if (!identical(request, _pending[key])) return;
    _pending.remove(key);
    if (!current(token, client)) return;
    if (!ok) {
      discard();
      return;
    }
    checked = DateTime.now().millisecondsSinceEpoch;
    ingest(row, fullText: text);
    save(batch: true);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(refresh());
    if (state == AppLifecycleState.paused && _saveTimer?.isActive == true) {
      save();
    }
  }

  int? _running;
  bool _repeat = false;
  bool get refreshing => _running == epoch;
  Future<void> refresh() async {
    if (!ToolFlags.radar || rules.isEmpty) return;
    if (refreshing) {
      _repeat = true;
      return;
    }
    final token = epoch;
    _running = token;
    _repeat = false;
    notifyListeners();
    try {
      final td = TdClient.shared, client = td.requestClientId;
      var updated = false;
      for (final chat
          in rules.values
              .where((r) => r['paused'] != true)
              .map((r) => r['chat'] as int)
              .toSet()) {
        if (!current(token, client)) return;
        try {
          final info = await td.queryTo({
            '@type': 'getChat',
            'chat_id': chat,
          }, client);
          if (!current(token, client)) return;
          if (info['has_protected_content'] == true ||
              !{
                ChatKind.group,
                ChatKind.channel,
              }.contains(TDParse.chatKind(info))) {
            revoke(chat);
            _repeat = true;
            return;
          }
          final data = await td.queryTo({
            '@type': 'getChatHistory',
            'chat_id': chat,
            'from_message_id': 0,
            'offset': 0,
            'limit': 100,
            'only_local': true,
          }, client);
          for (final m in data.objects('messages') ?? <Json>[]) {
            if (!current(token, client)) return;
            await _index(m, client, token);
          }
          if (current(token, client)) {
            checked = DateTime.now().millisecondsSinceEpoch;
            updated = true;
          }
        } on TdError catch (e) {
          if (current(token, client) && e.code == 403) {
            revoke(chat);
            _repeat = true;
            return;
          }
        } catch (_) {}
      }
      if (updated && current(token, client)) save();
    } finally {
      if (_running == token) {
        _running = null;
        notifyListeners();
        if (_repeat) unawaited(refresh());
      }
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    _saveTimer?.cancel();
    super.dispose();
  }
}

Future<bool> allowedSource(Json row, int client) async {
  final td = TdClient.shared;
  try {
    final props = await td.queryTo(
      {
        '@type': 'getMessageProperties',
        'chat_id': row['chat'],
        'message_id': row['id'],
      },
      client,
      refresh: true,
      timeout: const Duration(seconds: 4),
    );
    return props.boolean('can_be_copied') == true;
  } catch (_) {
    return false;
  }
}
