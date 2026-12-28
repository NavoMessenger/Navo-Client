//
//  summary_controller.dart
//
//  OpenAI-compatible chat summary preferences + short-lived result cache.
//

import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../auth/local_account_scope.dart';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'summary_result.dart';
import '../ai/telegram/preferences.dart';

class SummaryController extends ChangeNotifier with AccountScopedLocalData {
  SummaryController(
    this._prefs, {
    LocalAccountScope? scope,
    this.integrated = false,
  }) {
    bindAccountScope(_prefs, _loadAccount, scope: scope);
    _loadAccount();
  }

  final bool integrated;
  late final telegram = TelegramPreferences(
    _prefs,
    accountScope,
    notifyListeners,
  );
  int? lastTokens;
  static const _vault = FlutterSecureStorage();
  int _generation = 0;
  int get generation => _generation;
  String _key(String prefix) => accountScope.key(prefix);
  bool get hasLegacyKey =>
      (_prefs.getString(_apiKeyKey) ?? '').trim().isNotEmpty;
  String get legacyHost =>
      Uri.tryParse(_prefs.getString(_baseUrlKey) ?? defaultBaseUrl)?.host ?? '';
  bool _busy = false;
  bool get busy => _busy;
  void _loadAccount() {
    final version = ++_generation;
    lastTokens = null;
    _busy = false;
    _enabled =
        _prefs.getBool(_key(_enabledKey)) ??
        _prefs.getBool('summary.enabled') ??
        false;
    _baseUrl = defaultBaseUrl;
    _model = defaultModel;
    _useCustomConfig = false;
    _customApiKey = null;
    _loadCache();
    _usageDate = _prefs.getString(_key(_aiUsageDateKey)) ?? _todayKey();
    _usageChars = _prefs.getInt(_key(_aiUsageCharsKey)) ?? 0;
    _usageRequests = _prefs.getInt(_key(_aiUsageRequestsKey)) ?? 0;
    _rollUsageDay();
    if (_prefs.getBool(_key('ai.personal.configured')) == true) {
      _busy = true;
      _readVault(version);
    }
  }

  Future<void> _readVault(int version) async {
    try {
      final raw = await _vault.read(key: _key('ai.personal'));
      if (version != _generation || raw == null) return;
      final data = jsonDecode(raw) as Map;
      saveCustomConfiguration(
        baseUrl: data['url'],
        model: data['model'],
        apiKey: data['key'],
      );
    } catch (_) {
      // A locked or missing keychain never enables a fallback.
    } finally {
      if (version == _generation) {
        _busy = false;
        notifyListeners();
      }
    }
  }

  Future<bool> claimLegacy() async {
    final ok = await storePersonal(
      baseUrl: _prefs.getString(_baseUrlKey) ?? defaultBaseUrl,
      model: _prefs.getString(_modelKey) ?? defaultModel,
      apiKey: _prefs.getString(_apiKeyKey) ?? '',
    );
    if (ok) await _prefs.remove(_apiKeyKey);
    return ok;
  }

  Future<bool> storePersonal({
    required String baseUrl,
    required String model,
    required String apiKey,
  }) async {
    final url = normalizedApiBaseUrl(baseUrl);
    if (_busy || url == null || model.trim().isEmpty || apiKey.trim().isEmpty)
      return false;
    final version = _generation;
    final slotKey = _key('ai.personal');
    final raw = jsonEncode({
      'url': url,
      'key': apiKey.trim(),
      'model': model.trim(),
    });
    _busy = true;
    notifyListeners();
    try {
      await _vault.write(key: slotKey, value: raw);
      if (await _vault.read(key: slotKey) != raw || _generation != version)
        return false;
      if (!await _prefs.setBool(_key('ai.personal.configured'), true) ||
          _generation != version)
        return false;
      return saveCustomConfiguration(
        baseUrl: url,
        model: model,
        apiKey: apiKey,
      );
    } catch (_) {
      return false;
    } finally {
      if (version == _generation) {
        _busy = false;
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _generation++;
    super.dispose();
  }

  static const _enabledKey = 'ai.personal.enabled';
  static const _grantKey = 'ai.personal.manual.v1';
  bool get manualEnabled =>
      _enabled && (integrated || (_prefs.getBool(_key(_grantKey)) ?? false));
  bool get automaticTelegramAllowed =>
      integrated && isConfigured && telegram.automation;
  bool get aiRequestsPaused =>
      _prefs.getBool(_key('ai.personal.paused')) ?? false;
  set aiRequestsPaused(bool value) {
    if (aiRequestsPaused == value) return;
    _prefs.setBool(_key('ai.personal.paused'), value);
    notifyListeners();
  }

  static const _baseUrlKey = 'summary.baseUrl';
  static const _apiKeyKey = 'summary.apiKey';
  static const _modelKey = 'summary.model';

  static const _aiUsageDateKey = 'ai.usage.date';
  static const _aiUsageCharsKey = 'ai.usage.chars';
  static const _aiUsageRequestsKey = 'ai.usage.requests';

  String _todayKey() {
    final now = DateTime.now();
    return '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
  }

  late String _usageDate;
  int _usageChars = 0;
  int _usageRequests = 0;

  // Read-only projections avoid notifying listeners during a widget build.
  int get aiUsageRequests => _usageDate == _todayKey() ? _usageRequests : 0;
  int get aiUsageChars => _usageDate == _todayKey() ? _usageChars : 0;

  void _rollUsageDay() {
    final today = _todayKey();
    if (_usageDate == today) return;
    _usageDate = today;
    _usageChars = 0;
    _usageRequests = 0;
    _persistUsage();
  }

  /// Counts requests for display only. A manual pause still blocks dispatch.
  bool tryReserveAiRequest() {
    _rollUsageDay();
    if (aiRequestsPaused) return false;
    lastTokens = null;
    _usageRequests += 1;
    _persistUsage();
    return true;
  }

  void recordAiUsage({
    required int inputChars,
    required int outputChars,
    int? tokens,
  }) {
    lastTokens = tokens;
    _rollUsageDay();
    _usageChars += inputChars + outputChars;
    _persistUsage();
  }

  void _persistUsage() {
    _prefs.setString(_key(_aiUsageDateKey), _usageDate);
    _prefs.setInt(_key(_aiUsageCharsKey), _usageChars);
    _prefs.setInt(_key(_aiUsageRequestsKey), _usageRequests);
    notifyListeners();
  }

  static const _cacheKey = 'summary.cache.v2';

  static const defaultBaseUrl = 'https://integrate.api.nvidia.com/v1';
  static const legacyBuiltinBaseUrl = 'https://ollama.com/v1';
  static const legacyBuiltinModel = 'gemma4';
  static const defaultModel = 'nvidia/nemotron-3-nano-omni-30b-a3b-reasoning';
  static const cacheTtl = Duration(hours: 6);

  final SharedPreferences _prefs;
  late bool _enabled;
  late String _baseUrl;

  /// Non-empty only when the user saved a custom API key.
  /// Nullable so hot reload after field renames does not crash on stale instances.
  String? _customApiKey;
  late String _model;
  late bool _useCustomConfig;
  final Map<String, _CachedSummary> _cache = {};

  bool get enabled => _enabled;

  /// Effective base URL for API calls (defaults while not in custom mode).
  String get baseUrl => _useCustomConfig ? _baseUrl : defaultBaseUrl;

  /// The user-configured API key, or empty when unset.
  String get apiKey => _customApiKey ?? '';

  /// Effective model for API calls (defaults while not in custom mode).
  String get model => _useCustomConfig ? _model : defaultModel;

  bool get usesNvidiaReasoning =>
      baseUrl.replaceAll(RegExp(r'/+$'), '') == defaultBaseUrl &&
      model == defaultModel;

  bool get useCustomConfig => _useCustomConfig;
  bool get isUsingDefaults => !_useCustomConfig;

  String get effectiveApiKey => _useCustomConfig ? apiKey : '';

  static String? normalizedApiBaseUrl(String value) {
    final uri = Uri.tryParse(value.trim());
    if (uri == null ||
        (uri.scheme != 'https' &&
            !(uri.scheme == 'http' &&
                const {'localhost', '127.0.0.1', '::1'}.contains(uri.host))) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      return null;
    }
    return value
        .trim()
        .replaceAll(RegExp(r'/+$'), '')
        .replaceFirst(RegExp(r'/chat/completions$'), '');
  }

  bool saveCustomConfiguration({
    required String baseUrl,
    required String model,
    required String apiKey,
  }) {
    final endpoint = normalizedApiBaseUrl(baseUrl);
    final name = model.trim();
    final key = apiKey.trim();
    if (endpoint == null || name.isEmpty || key.isEmpty) return false;
    _baseUrl = endpoint;
    _model = name;
    _customApiKey = key;
    _useCustomConfig = true;
    notifyListeners();
    return true;
  }

  String get customBaseUrl => _baseUrl;
  String get customModel => _model;

  /// Whether the endpoint, model, and user credential are complete.
  bool get hasConfiguration =>
      normalizedApiBaseUrl(baseUrl) != null &&
      model.trim().isNotEmpty &&
      effectiveApiKey.isNotEmpty;

  /// Usable from summary entry points only while the feature is enabled.
  bool get isConfigured =>
      manualEnabled &&
      !aiRequestsPaused &&
      (integrated ? telegram.defaultModel != null : hasConfiguration);

  set enabled(bool value) {
    if (_enabled == value && manualEnabled == value) return;
    _prefs.setBool(_key(_grantKey), value);
    _enabled = value;
    _prefs.setBool(_key(_enabledKey), value);
    notifyListeners();
  }

  @visibleForTesting
  set useCustomConfig(bool value) {
    _useCustomConfig = value;
    notifyListeners();
  }

  @visibleForTesting
  set baseUrl(String value) {
    _baseUrl = value;
    _customApiKey = null;
    _enabled = true;
    notifyListeners();
  }

  @visibleForTesting
  set apiKey(String value) {
    _customApiKey = value.trim();
    _enabled = true;
    _useCustomConfig = true;
    notifyListeners();
  }

  @visibleForTesting
  set model(String value) {
    _model = value;
    notifyListeners();
  }

  void restoreDefaults() {
    _generation++;
    _busy = false;
    _enabled = false;
    _baseUrl = defaultBaseUrl;
    _model = defaultModel;
    _customApiKey = null;
    _useCustomConfig = false;
    _prefs.remove(_key(_grantKey));
    _prefs.setBool(_key(_enabledKey), false);
    _prefs.remove(_key('ai.personal.reply'));
    _prefs.remove(_key('ai.personal.mode'));
    if (_prefs.containsKey('summary.enabled'))
      _prefs.setBool('summary.enabled', false);
    if (_prefs.containsKey(_key('ai.personal.configured'))) {
      _prefs.remove(_key('ai.personal.configured'));
      _vault.delete(key: _key('ai.personal')).catchError((Object _) {});
    }
    notifyListeners();
  }

  String _cacheKeyFor({
    required int chatId,
    required int lastMessageId,
    required SummaryTimeRange range,
    String? contextFingerprint,
  }) =>
      '$chatId:$lastMessageId:${range.cacheKey}${contextFingerprint == null ? '' : ':$contextFingerprint'}';

  SummaryResult? cachedSummary({
    required int chatId,
    required int lastMessageId,
    required SummaryTimeRange range,
    String? contextFingerprint,
  }) {
    final key = _cacheKeyFor(
      chatId: chatId,
      lastMessageId: lastMessageId,
      range: range,
      contextFingerprint: contextFingerprint,
    );
    final entry = _cache[key];
    if (entry == null) return null;
    if (DateTime.now().difference(entry.at) > cacheTtl) {
      _cache.remove(key);
      _saveCache();
      return null;
    }
    return entry.result;
  }

  void putCache({
    required int chatId,
    required int lastMessageId,
    required SummaryTimeRange range,
    required SummaryResult result,
    String? contextFingerprint,
  }) {
    final key = _cacheKeyFor(
      chatId: chatId,
      lastMessageId: lastMessageId,
      range: range,
      contextFingerprint: contextFingerprint,
    );
    if (contextFingerprint != null) {
      final prefix = '$chatId:$lastMessageId:${range.cacheKey}';
      _cache.removeWhere(
        (cachedKey, _) =>
            cachedKey == prefix || cachedKey.startsWith('$prefix:'),
      );
    }
    _cache[key] = _CachedSummary(result: result, at: DateTime.now());
    if (_cache.length > 40) {
      final sorted = _cache.entries.toList()
        ..sort((a, b) => a.value.at.compareTo(b.value.at));
      for (final e in sorted.take(_cache.length - 40)) {
        _cache.remove(e.key);
      }
    }
    _saveCache();
    notifyListeners();
  }

  void forgetResult(int chat, int id) {
    _cache.removeWhere((k, _) => k.startsWith('$chat:$id:'));
    _saveCache();
    notifyListeners();
  }

  /// Flattened cache entries for work-memory search (chatId parsed from key).
  List<({int chatId, int lastMessageId, SummaryResult result, DateTime at})>
  get workMemoryEntries {
    final out =
        <
          ({int chatId, int lastMessageId, SummaryResult result, DateTime at})
        >[];
    final now = DateTime.now();
    for (final e in _cache.entries) {
      if (now.difference(e.value.at) > cacheTtl) continue;
      final parts = e.key.split(':');
      if (parts.length < 2) continue;
      final chatId = int.tryParse(parts[0]);
      final lastMessageId = int.tryParse(parts[1]);
      if (chatId == null || lastMessageId == null) continue;
      out.add((
        chatId: chatId,
        lastMessageId: lastMessageId,
        result: e.value.result,
        at: e.value.at,
      ));
    }
    return out;
  }

  void _loadCache() {
    _cache.clear();
    // Prefer v2; fall back to legacy plain-text cache key once.
    final raw = accountScope.read(_cacheKey, legacyKeys: ['summary.cache']);
    if (raw == null || raw.isEmpty) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      for (final entry in decoded.entries) {
        final value = entry.value;
        if (value is! Map) continue;
        final atMs = (value['at'] as num?)?.toInt();
        if (atMs == null) continue;
        final payload = value.containsKey('result')
            ? value['result']
            : value['text'];
        final result = SummaryResult.fromCachePayload(payload);
        if (result == null) continue;
        _cache['${entry.key}'] = _CachedSummary(
          result: result,
          at: DateTime.fromMillisecondsSinceEpoch(atMs),
        );
      }
    } catch (error) {
      debugPrint('Summary cache load failed: $error');
    }
  }

  void _saveCache() {
    final map = <String, dynamic>{};
    for (final e in _cache.entries) {
      map[e.key] = {
        'result': e.value.result.toJson(),
        'at': e.value.at.millisecondsSinceEpoch,
      };
    }
    _prefs.setString(accountScope.key(_cacheKey), jsonEncode(map));
  }
}

class _CachedSummary {
  const _CachedSummary({required this.result, required this.at});
  final SummaryResult result;
  final DateTime at;
}
