//
//  keyword_blocker.dart
//
//  Local anti-spam filter. Rules are stored in SharedPreferences and applied
//  client-side only (hide from transcript / notifications / list previews —
//  never deletes or bans server-side). Extends the legacy keyword list with
//  content-type rules, behavior rules (repeat / flood / all-caps / emoji /
//  suspicious domains) and whitelists, all user-customizable.
//

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../tdlib/td_models.dart';

enum SpamRuleCategory { keyword, contentType, behavior }

/// A single anti-spam rule. [config] shape depends on [category]:
/// - keyword:   `{'value': '广告'}` (value may use `re:`/`/pat/i` regex forms)
/// - contentType: `{'type': 'link'|'forward'|'media'|'sticker'|'voice'|'other'}`
/// - behavior:  `{'kind': 'repeat'|'flood'|'allCaps'|'emoji'|'suspiciousDomain',
///               ...thresholds}`
class SpamRule {
  const SpamRule({
    required this.id,
    required this.category,
    this.config = const {},
    this.enabled = true,
  });

  final String id;
  final SpamRuleCategory category;
  final Map<String, dynamic> config;
  final bool enabled;

  SpamRule copyWith({bool? enabled, Map<String, dynamic>? config}) => SpamRule(
    id: id,
    category: category,
    config: config ?? this.config,
    enabled: enabled ?? this.enabled,
  );

  factory SpamRule.fromJson(Map<String, dynamic> json) => SpamRule(
    id: json['id'] as String? ?? '',
    category: SpamRuleCategory.values.firstWhere(
      (c) => c.name == json['category'],
      orElse: () => SpamRuleCategory.keyword,
    ),
    config: (json['config'] as Map?)?.cast<String, dynamic>() ?? const {},
    enabled: json['enabled'] as bool? ?? true,
  );

  Map<String, dynamic> toJson() =>
      {'id': id, 'category': category.name, 'config': config, 'enabled': enabled};
}

/// Lightweight snapshot of a live incoming message for repeat/flood rules.
/// Kept per-chat inside ChatViewModel; the controller itself stays stateless.
class SpamSample {
  const SpamSample({
    required this.senderId,
    required this.textHash,
    required this.contentType,
    required this.unixTime,
  });

  final int? senderId;
  final int textHash;
  final String? contentType;
  final int unixTime;
}

class KeywordBlocker extends ChangeNotifier {
  KeywordBlocker._();
  static final KeywordBlocker shared = KeywordBlocker._();

  static const _legacyKeywordsKey = 'spamBlockKeywords';
  static const _rulesKey = 'spamFilterRules.v1';
  static const _configKey = 'spamFilterConfig.v1';
  static const _urlKey = 'spamBlockKeywordListUrl';
  static const _enabledKey = 'spamBlockKeywordsEnabled';

  /// Built-in starter pack when the keyword list is empty.
  static const starterKeywords = <String>[
    '广告',
    '優惠',
    '优惠',
    '加微信',
    '加V',
    '免费领取',
    '点击领取',
    '限时优惠',
    '代刷',
    '赌场',
    '博彩',
    'crypto giveaway',
    'airdrop',
    'free money',
    'click here',
  ];

  static const contentTypeTypes = <String>[
    'link',
    'forward',
    'media',
    'sticker',
    'voice',
    'other',
  ];

  static const behaviorKinds = <String>[
    'repeat',
    'flood',
    'allCaps',
    'emoji',
    'suspiciousDomain',
  ];

  /// Common URL shorteners / link-trackers flagged by the suspicious-domain rule.
  static const _defaultSuspiciousDomains = <String>[
    'bit.ly',
    'tinyurl.com',
    'goo.gl',
    't.co',
    'is.gd',
    'cutt.ly',
    'rebrand.ly',
    'shorturl.at',
    'tiny.cc',
    'ow.ly',
    'buff.ly',
    'adf.ly',
    'shorte.st',
    'bc.vc',
    'linktr.ee',
    'heylink.me',
    'taplink.cc',
  ];

  static const _suspiciousTlds = <String>[
    '.top',
    '.xyz',
    '.buzz',
    '.click',
    '.work',
    '.icu',
    '.tk',
    '.ml',
    '.ga',
    '.cf',
    '.gq',
    '.loan',
    '.win',
    '.bid',
    '.vip',
    '.live',
  ];

  SharedPreferences? _prefs;
  List<SpamRule> _rules = const [];
  String _listUrl = '';
  bool _enabled = false;
  bool _adminBypass = true;
  bool _wordBoundary = false;
  List<String> _whitelistWords = const [];
  List<String> _whitelistDomains = const [];
  List<String> _trustedSenders = const [];
  List<String> _customDomains = const [];
  int _idCounter = 0;

  List<String> get keywords => List.unmodifiable(
    [
      for (final rule in _rules)
        if (rule.category == SpamRuleCategory.keyword)
          rule.config['value'] as String? ?? '',
    ],
  );

  List<SpamRule> get rules => List.unmodifiable(_rules);
  String get listUrl => _listUrl;
  bool get filteringEnabled => _enabled;
  bool get adminBypass => _adminBypass;
  bool get wordBoundary => _wordBoundary;
  List<String> get whitelistWords => List.unmodifiable(_whitelistWords);
  List<String> get whitelistDomains => List.unmodifiable(_whitelistDomains);
  List<String> get trustedSenders => List.unmodifiable(_trustedSenders);
  List<String> get customDomains => List.unmodifiable(_customDomains);

  /// Filtering is active when enabled and at least one rule is enabled.
  bool get isEnabled => _enabled && _rules.any((rule) => rule.enabled);

  void initialize(SharedPreferences prefs) {
    _prefs = prefs;
    _enabled = prefs.getBool(_enabledKey) ?? false;
    _listUrl = prefs.getString(_urlKey)?.trim() ?? '';
    _loadConfig();
    _loadRules();
    // 确保内容类型/行为规则存在（幂等），迁移后的用户也拥有完整 UI。
    _ensureDefaultCategoryRules();
  }

  // MARK: - Matching

  /// Text-only matching used by notifications / chat-list previews /
  /// smart replies: keyword + regex rules with whitelist exemption.
  bool matches(String text) {
    if (!_enabled || text.trim().isEmpty) return false;
    if (!isEnabled) return false;
    if (_whitelistWords.any(
      (w) => text.toLowerCase().contains(w.toLowerCase()),
    )) {
      return false;
    }
    for (final rule in _rules) {
      if (!rule.enabled || rule.category != SpamRuleCategory.keyword) continue;
      final value = rule.config['value'] as String? ?? '';
      if (_keywordMatches(value, text)) return true;
    }
    return false;
  }

  /// Full-message matching used by the transcript: keywords + content types +
  /// behavior rules, with admin/trusted bypass and whitelists.
  /// [recentSamples] is the per-chat buffer of live incoming messages.
  bool matchesMessage(ChatMessage message, {List<SpamSample>? recentSamples}) {
    if (!_enabled || !isEnabled) return false;
    if (_adminBypass &&
        (message.senderRole == MemberRole.owner ||
            message.senderRole == MemberRole.admin)) {
      return false;
    }
    if (_trustedSenders.isNotEmpty && _isTrustedSender(message)) return false;
    final text = message.text;
    if (_whitelistWords.any(
      (w) => text.toLowerCase().contains(w.toLowerCase()),
    )) {
      return false;
    }

    for (final rule in _rules) {
      if (!rule.enabled || rule.category != SpamRuleCategory.keyword) continue;
      final value = rule.config['value'] as String? ?? '';
      if (_keywordMatches(value, text)) return true;
    }

    final hasLink = _containsUrl(text);
    final linkExempt = hasLink && _isLinkWhitelisted(text);
    for (final rule in _rules) {
      if (!rule.enabled || rule.category != SpamRuleCategory.contentType) {
        continue;
      }
      if (_contentTypeMatches(
        rule.config['type'] as String?,
        message,
        hasLink: hasLink,
        linkExempt: linkExempt,
      )) {
        return true;
      }
    }

    for (final rule in _rules) {
      if (!rule.enabled || rule.category != SpamRuleCategory.behavior) continue;
      if (_behaviorMatches(
        rule,
        message,
        text,
        recentSamples: recentSamples,
        hasLink: hasLink,
        linkExempt: linkExempt,
      )) {
        return true;
      }
    }
    return false;
  }

  bool _keywordMatches(String rule, String text) {
    final regex = _regexFromRule(rule);
    if (regex != null) return regex.hasMatch(text);
    final needle = rule.toLowerCase();
    if (needle.isEmpty) return false;
    if (_wordBoundary) {
      return _wordBoundaryRegExp(needle).hasMatch(text.toLowerCase());
    }
    return text.toLowerCase().contains(needle);
  }

  static RegExp _wordBoundaryRegExp(String needle) => RegExp(
    '(^|[^\\p{L}\\p{N}])${RegExp.escape(needle)}([^\\p{L}\\p{N}]|\$)',
    caseSensitive: false,
    unicode: true,
  );

  bool _contentTypeMatches(
    String? type,
    ChatMessage m, {
    required bool hasLink,
    required bool linkExempt,
  }) {
    switch (type) {
      case 'link':
        return hasLink && !linkExempt;
      case 'forward':
        return m.forwardOrigin != null || m.forwardFromUserId != null;
      case 'media':
        return m.image != null ||
            m.video != null ||
            m.document != null ||
            m.music != null ||
            m.isAnimation;
      case 'sticker':
        return m.stickerFileId != null ||
            m.animatedSticker != null ||
            m.videoSticker != null;
      case 'voice':
        return m.voice != null;
      case 'other':
        return m.poll != null ||
            m.location != null ||
            m.gift != null ||
            m.checklist != null ||
            (m.contentType != null &&
                m.contentType != 'messageText' &&
                m.contentType != 'messagePhoto' &&
                m.contentType != 'messageVideo' &&
                m.contentType != 'messageAnimation' &&
                m.contentType != 'messageDocument' &&
                m.contentType != 'messageAudio' &&
                m.contentType != 'messageSticker' &&
                m.contentType != 'messageVoiceNote' &&
                m.contentType != 'messageVideoNote');
      default:
        return false;
    }
  }

  bool _behaviorMatches(
    SpamRule rule,
    ChatMessage message,
    String text, {
    required List<SpamSample>? recentSamples,
    required bool hasLink,
    required bool linkExempt,
  }) {
    final config = rule.config;
    switch (config['kind']) {
      case 'repeat':
        final count = (config['count'] as num?)?.toInt() ?? 3;
        final window = (config['windowSeconds'] as num?)?.toInt() ?? 60;
        return _repeatedCount(recentSamples, message, window) >= count;
      case 'flood':
        final count = (config['count'] as num?)?.toInt() ?? 5;
        final window = (config['windowSeconds'] as num?)?.toInt() ?? 10;
        return _floodCount(recentSamples, message, window) >= count;
      case 'allCaps':
        final ratio = (config['ratio'] as num?)?.toDouble() ?? 0.7;
        final minLength = (config['minLength'] as num?)?.toInt() ?? 6;
        return _isAllCaps(text, ratio: ratio, minLength: minLength);
      case 'emoji':
        final count = (config['count'] as num?)?.toInt() ?? 5;
        return _emojiCount(text) >= count;
      case 'suspiciousDomain':
        return hasLink && !linkExempt && _containsSuspiciousDomain(text);
      default:
        return false;
    }
  }

  int _repeatedCount(
    List<SpamSample>? samples,
    ChatMessage message,
    int windowSeconds,
  ) {
    if (samples == null || samples.isEmpty || message.senderId == null) {
      return 0;
    }
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final hash = message.text.hashCode;
    var count = 0;
    for (final sample in samples) {
      if (sample.senderId == message.senderId &&
          sample.textHash == hash &&
          now - sample.unixTime <= windowSeconds) {
        count++;
      }
    }
    return count;
  }

  int _floodCount(
    List<SpamSample>? samples,
    ChatMessage message,
    int windowSeconds,
  ) {
    if (samples == null || samples.isEmpty || message.senderId == null) {
      return 0;
    }
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    var count = 0;
    for (final sample in samples) {
      if (sample.senderId == message.senderId &&
          now - sample.unixTime <= windowSeconds) {
        count++;
      }
    }
    return count;
  }

  static final _urlRegExp = RegExp(
    r'(https?://|www\.|t\.me/|telegram\.me/|\b[a-z0-9][a-z0-9-]{1,}(\.[a-z0-9-]{2,})+\b)',
    caseSensitive: false,
  );

  static final _domainRegExp = RegExp(
    r'\b[a-z0-9][a-z0-9-]{1,}(\.[a-z0-9-]{2,})+\b',
    caseSensitive: false,
  );

  static bool _containsUrl(String text) => _urlRegExp.hasMatch(text);

  bool _isLinkWhitelisted(String text) {
    final domains = _domainRegExp
        .allMatches(text)
        .map((m) => m.group(0)!.toLowerCase())
        .toList();
    if (domains.isEmpty) return false;
    final allowed = _whitelistDomains.map((d) => d.toLowerCase()).toSet();
    return domains.every(allowed.contains);
  }

  bool _containsSuspiciousDomain(String text) {
    final custom = _customDomains.map((d) => d.toLowerCase()).toSet();
    for (final match in _domainRegExp.allMatches(text)) {
      final domain = match.group(0)!.toLowerCase();
      if (_defaultSuspiciousDomains.contains(domain) || custom.contains(domain)) {
        return true;
      }
      for (final tld in _suspiciousTlds) {
        if (domain.endsWith(tld)) return true;
      }
    }
    return false;
  }

  bool _isTrustedSender(ChatMessage message) {
    final id = message.senderId?.toString();
    final name = (message.senderName ?? message.senderTitle ?? '')
        .toLowerCase()
        .trim();
    if (id == null && name.isEmpty) return false;
    for (final trusted in _trustedSenders) {
      final t = trusted.trim();
      if (t.isEmpty) continue;
      if (id != null && t == id) return true;
      if (t.toLowerCase() == name) return true;
    }
    return false;
  }

  bool _isAllCaps(String text, {required double ratio, required int minLength}) {
    var letters = 0;
    var upper = 0;
    for (final code in text.runes) {
      if ((code >= 0x41 && code <= 0x5A) || (code >= 0x61 && code <= 0x7A)) {
        letters++;
        if (code >= 0x41 && code <= 0x5A) upper++;
      }
    }
    if (letters < minLength) return false;
    return upper / letters >= ratio;
  }

  static final _emojiRegExp = RegExp(
    r'[\u{1F000}-\u{1FAFF}\u{2600}-\u{27BF}\u{2B00}-\u{2BFF}\u{2190}-\u{21FF}\u{FE0F}]',
    unicode: true,
  );

  static int _emojiCount(String text) => _emojiRegExp.allMatches(text).length;

  // MARK: - Rule / config management

  bool isContentTypeEnabled(String type) {
    final rule = _ruleFor('ct.$type');
    return rule?.enabled ?? false;
  }

  void setContentTypeEnabled(String type, bool value) {
    _updateRule('ct.$type', enabled: value);
  }

  bool isBehaviorEnabled(String kind) {
    final rule = _ruleFor('bh.$kind');
    return rule?.enabled ?? false;
  }

  Map<String, dynamic> behaviorConfig(String kind) {
    final rule = _ruleFor('bh.$kind');
    return Map<String, dynamic>.from(rule?.config ?? const {});
  }

  void updateBehaviorConfig(String kind, Map<String, dynamic> config) {
    _updateRule('bh.$kind', config: config);
  }

  void setRuleEnabled(String id, bool enabled) => _updateRule(id, enabled: enabled);

  void updateRuleConfig(String id, Map<String, dynamic> config) =>
      _updateRule(id, config: config);

  void setAdminBypass(bool value) {
    if (_adminBypass == value) return;
    _adminBypass = value;
    _saveConfig();
  }

  void setWordBoundary(bool value) {
    if (_wordBoundary == value) return;
    _wordBoundary = value;
    _saveConfig();
  }

  void addWhitelistWord(String value) =>
      _addToList(_whitelistWords, value, (v) {
        _whitelistWords = v;
        _saveConfig();
      });

  void removeWhitelistWord(String value) =>
      _removeFromList(_whitelistWords, value, (v) {
        _whitelistWords = v;
        _saveConfig();
      });

  void addWhitelistDomain(String value) =>
      _addToList(_whitelistDomains, value, (v) {
        _whitelistDomains = v;
        _saveConfig();
      });

  void removeWhitelistDomain(String value) =>
      _removeFromList(_whitelistDomains, value, (v) {
        _whitelistDomains = v;
        _saveConfig();
      });

  void addTrustedSender(String value) =>
      _addToList(_trustedSenders, value, (v) {
        _trustedSenders = v;
        _saveConfig();
      });

  void removeTrustedSender(String value) =>
      _removeFromList(_trustedSenders, value, (v) {
        _trustedSenders = v;
        _saveConfig();
      });

  void addCustomDomain(String value) =>
      _addToList(_customDomains, value, (v) {
        _customDomains = v;
        _saveConfig();
      });

  void removeCustomDomain(String value) =>
      _removeFromList(_customDomains, value, (v) {
        _customDomains = v;
        _saveConfig();
      });

  void add(String value) {
    final keyword = _normalize(value);
    if (keyword == null) return;
    final lower = keyword.toLowerCase();
    if (keywords.any((k) => k.toLowerCase() == lower)) return;
    _rules = [
      ..._rules,
      SpamRule(
        id: _newId(),
        category: SpamRuleCategory.keyword,
        config: {'value': keyword},
      ),
    ];
    _saveRules();
  }

  void remove(String value) {
    final lower = value.toLowerCase();
    final next = _rules
        .where(
          (rule) =>
              rule.category != SpamRuleCategory.keyword ||
              (rule.config['value'] as String? ?? '').toLowerCase() != lower,
        )
        .toList();
    if (next.length == _rules.length) return;
    _rules = next;
    _saveRules();
  }

  void replaceAll(List<String> values) {
    final kept = _rules
        .where((rule) => rule.category != SpamRuleCategory.keyword)
        .toList();
    final keywordRules = <SpamRule>[
      for (final value in _normalizeList(values))
        SpamRule(
          id: _newId(),
          category: SpamRuleCategory.keyword,
          config: {'value': value},
        ),
    ];
    _rules = [...kept, ...keywordRules];
    _saveRules();
  }

  void setListUrl(String value) {
    _listUrl = value.trim();
    _prefs?.setString(_urlKey, _listUrl);
    notifyListeners();
  }

  void setFilteringEnabled(bool value) {
    if (_enabled == value) return;
    _enabled = value;
    _prefs?.setBool(_enabledKey, value);
    notifyListeners();
  }

  /// Merges [starterKeywords] when the keyword list is empty.
  void ensureStarterKeywords() {
    if (keywords.isNotEmpty) return;
    replaceAll(starterKeywords);
  }

  Future<int> refreshFromUrl() async {
    final uri = Uri.tryParse(_listUrl);
    if (uri == null || !(uri.isScheme('http') || uri.isScheme('https'))) {
      throw const FormatException('Invalid keyword list URL');
    }
    final client = HttpClient();
    try {
      final request = await client.getUrl(uri);
      request.headers.set(HttpHeaders.acceptHeader, 'text/plain,*/*');
      final response = await request.close();
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException('HTTP ${response.statusCode}', uri: uri);
      }
      final body = await utf8.decodeStream(response);
      final remote = _parseList(body);
      final existing = keywords.map((k) => k.toLowerCase()).toSet();
      final newRules = <SpamRule>[
        for (final value in _normalizeList(remote))
          if (existing.add(value.toLowerCase()))
            SpamRule(
              id: _newId(),
              category: SpamRuleCategory.keyword,
              config: {'value': value},
            ),
      ];
      if (newRules.isNotEmpty) {
        _rules = [..._rules, ...newRules];
        _saveRules();
      }
      return newRules.length;
    } finally {
      client.close(force: true);
    }
  }

  // MARK: - Persistence

  void _loadRules() {
    final raw = _prefs?.getString(_rulesKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          _rules = decoded
              .whereType<Map>()
              .map((e) => SpamRule.fromJson(e.cast<String, dynamic>()))
              .toList();
          return;
        }
      } catch (_) {}
    }
    // 迁移旧关键词列表为 keyword 规则。
    final legacy = _prefs?.getStringList(_legacyKeywordsKey) ?? const [];
    _rules = _defaultRules(_normalizeList(legacy));
    _saveRules();
  }

  void _saveRules() {
    _prefs?.setString(
      _rulesKey,
      jsonEncode([for (final rule in _rules) rule.toJson()]),
    );
    notifyListeners();
  }

  void _loadConfig() {
    final raw = _prefs?.getString(_configKey);
    if (raw == null || raw.isEmpty) return;
    try {
      final json = jsonDecode(raw);
      if (json is! Map) return;
      _adminBypass = json['adminBypass'] as bool? ?? true;
      _wordBoundary = json['wordBoundary'] as bool? ?? false;
      _whitelistWords = _stringList(json['whitelistWords']);
      _whitelistDomains = _stringList(json['whitelistDomains']);
      _trustedSenders = _stringList(json['trustedSenders']);
      _customDomains = _stringList(json['customDomains']);
    } catch (_) {}
  }

  void _saveConfig() {
    _prefs?.setString(
      _configKey,
      jsonEncode({
        'adminBypass': _adminBypass,
        'wordBoundary': _wordBoundary,
        'whitelistWords': _whitelistWords,
        'whitelistDomains': _whitelistDomains,
        'trustedSenders': _trustedSenders,
        'customDomains': _customDomains,
      }),
    );
    notifyListeners();
  }

  void _ensureDefaultCategoryRules() {
    var changed = false;
    for (final type in contentTypeTypes) {
      if (_ruleFor('ct.$type') != null) continue;
      _rules = [
        ..._rules,
        SpamRule(
          id: 'ct.$type',
          category: SpamRuleCategory.contentType,
          config: {'type': type},
          enabled: false,
        ),
      ];
      changed = true;
    }
    const behaviorDefaults = <String, Map<String, dynamic>>{
      'repeat': {'kind': 'repeat', 'count': 3, 'windowSeconds': 60},
      'flood': {'kind': 'flood', 'count': 5, 'windowSeconds': 10},
      'allCaps': {'kind': 'allCaps', 'ratio': 0.7, 'minLength': 6},
      'emoji': {'kind': 'emoji', 'count': 5},
      'suspiciousDomain': {'kind': 'suspiciousDomain'},
    };
    for (final entry in behaviorDefaults.entries) {
      if (_ruleFor('bh.${entry.key}') != null) continue;
      _rules = [
        ..._rules,
        SpamRule(
          id: 'bh.${entry.key}',
          category: SpamRuleCategory.behavior,
          config: entry.value,
          enabled: false,
        ),
      ];
      changed = true;
    }
    if (changed) _saveRules();
  }

  List<SpamRule> _defaultRules(List<String> legacyKeywords) => [
    for (final value in legacyKeywords)
      SpamRule(
        id: _newId(),
        category: SpamRuleCategory.keyword,
        config: {'value': value},
      ),
  ];

  SpamRule? _ruleFor(String id) {
    for (final rule in _rules) {
      if (rule.id == id) return rule;
    }
    return null;
  }

  void _updateRule(String id, {bool? enabled, Map<String, dynamic>? config}) {
    var changed = false;
    _rules = [
      for (final rule in _rules)
        if (rule.id == id)
          rule.copyWith(enabled: enabled, config: config)
        else
          rule,
    ];
    // 判定是否存在该 id，避免无操作时也持久化。
    for (final rule in _rules) {
      if (rule.id == id) {
        changed = true;
        break;
      }
    }
    if (changed) _saveRules();
  }

  void _addToList(
    List<String> current,
    String value,
    void Function(List<String>) commit,
  ) {
    final item = _normalize(value);
    if (item == null) return;
    final lower = item.toLowerCase();
    if (current.any((v) => v.toLowerCase() == lower)) return;
    commit([...current, item]);
  }

  void _removeFromList(
    List<String> current,
    String value,
    void Function(List<String>) commit,
  ) {
    final lower = value.toLowerCase();
    final next = current.where((v) => v.toLowerCase() != lower).toList();
    if (next.length == current.length) return;
    commit(next);
  }

  String _newId() =>
      'kw${DateTime.now().microsecondsSinceEpoch}_${_idCounter++}';

  static List<String> _stringList(Object? value) {
    if (value is! List) return const [];
    return value.whereType<String>().toList();
  }

  static List<String> _normalizeList(List<String> values) {
    final out = <String>[];
    final seen = <String>{};
    for (final value in values) {
      final keyword = _normalize(value);
      if (keyword == null) continue;
      final key = keyword.toLowerCase();
      if (seen.add(key)) out.add(keyword);
    }
    return out;
  }

  static String? _normalize(String value) {
    final keyword = value.trim();
    return keyword.isEmpty ? null : keyword;
  }

  static List<String> _parseList(String body) {
    return body.split(RegExp(r'\r?\n')).map((line) => line.trim()).where((
      line,
    ) {
      if (line.isEmpty) return false;
      if (line.startsWith('#') || line.startsWith('//')) return false;
      return true;
    }).toList();
  }

  static RegExp? _regexFromRule(String rule) {
    final trimmed = rule.trim();
    if (trimmed.startsWith('re:') || trimmed.startsWith('regex:')) {
      final pattern = trimmed.substring(trimmed.indexOf(':') + 1).trim();
      if (pattern.isEmpty) return null;
      return _safeRegex(pattern, caseSensitive: false);
    }
    if (trimmed.length >= 2 && trimmed.startsWith('/')) {
      final lastSlash = trimmed.lastIndexOf('/');
      if (lastSlash > 0) {
        final pattern = trimmed.substring(1, lastSlash);
        final flags = trimmed.substring(lastSlash + 1);
        return _safeRegex(pattern, caseSensitive: !flags.contains('i'));
      }
    }
    return null;
  }

  static RegExp? _safeRegex(String pattern, {required bool caseSensitive}) {
    try {
      return RegExp(pattern, caseSensitive: caseSensitive);
    } catch (_) {
      return null;
    }
  }
}
