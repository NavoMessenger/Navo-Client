//
//  summary_controller.dart
//
//  OpenAI-compatible chat summary preferences + short-lived result cache.
//

import 'dart:convert';
import '../auth/local_account_scope.dart';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'summary_result.dart';

class SummaryController extends ChangeNotifier with AccountScopedLocalData {
  SummaryController(this._prefs, {LocalAccountScope? scope})
    : _enabled = _prefs.getBool(_enabledKey) ?? false,
      _baseUrl = _prefs.getString(_baseUrlKey) ?? defaultBaseUrl,
      _customApiKey = _readCustomApiKey(_prefs.getString(_apiKeyKey)),
      _model = _prefs.getString(_modelKey) ?? defaultModel,
      _useCustomConfig = _resolveUseCustomConfig(_prefs) {
    if (!_useCustomConfig &&
        _customApiKey == null &&
        (_baseUrl == legacyBuiltinBaseUrl || _baseUrl == defaultBaseUrl) &&
        (_model == legacyBuiltinModel || _model == defaultModel)) {
      if (_baseUrl != defaultBaseUrl) {
        _baseUrl = defaultBaseUrl;
        _prefs.setString(_baseUrlKey, _baseUrl);
      }
      if (_model != defaultModel) {
        _model = defaultModel;
        _prefs.setString(_modelKey, _model);
      }
    }
    bindAccountScope(_prefs, _loadCache, scope: scope);
    _loadCache();
    _usageDate = _prefs.getString(_aiUsageDateKey) ?? _todayKey();
    _usageChars = _prefs.getInt(_aiUsageCharsKey) ?? 0;
    _usageRequests = _prefs.getInt(_aiUsageRequestsKey) ?? 0;
    _rollUsageDay();
  }

  static String? _readCustomApiKey(String? raw) {
    final t = raw?.trim() ?? '';
    return t.isEmpty ? null : t;
  }

  /// Migrate: if the flag was never saved, infer from existing custom values.
  static bool _resolveUseCustomConfig(SharedPreferences prefs) {
    if (prefs.containsKey(_useCustomConfigKey)) {
      return prefs.getBool(_useCustomConfigKey) ?? false;
    }
    final customKey = _readCustomApiKey(prefs.getString(_apiKeyKey));
    final baseUrl = prefs.getString(_baseUrlKey) ?? defaultBaseUrl;
    final model = prefs.getString(_modelKey) ?? defaultModel;
    final inferred =
        customKey != null ||
        !((baseUrl == defaultBaseUrl || baseUrl == legacyBuiltinBaseUrl) &&
            (model == defaultModel || model == legacyBuiltinModel));
    prefs.setBool(_useCustomConfigKey, inferred);
    return inferred;
  }

  static const _enabledKey = 'summary.enabled';
  static const _baseUrlKey = 'summary.baseUrl';
  static const _apiKeyKey = 'summary.apiKey';
  static const _modelKey = 'summary.model';
  static const _useCustomConfigKey = 'summary.useCustomConfig';
  static const _aiUsageDateKey = 'ai.usage.date';
  static const _aiUsageCharsKey = 'ai.usage.chars';
  static const _aiUsageRequestsKey = 'ai.usage.requests';

  /// Daily safety budget so a misconfigured key cannot silently burn tokens.
  static const aiDailyRequestLimit = 800;
  static const aiDailyCharLimit = 3000000;

  String _todayKey() {
    final now = DateTime.now();
    return '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
  }

  late String _usageDate;
  int _usageChars = 0;
  int _usageRequests = 0;

  int get aiUsageRequests => _usageRequests;
  int get aiUsageChars => _usageChars;
  int get aiUsageRequestLimit => aiDailyRequestLimit;
  int get aiUsageCharLimit => aiDailyCharLimit;
  bool get aiQuotaExceeded =>
      _usageRequests >= aiDailyRequestLimit || _usageChars >= aiDailyCharLimit;

  void _rollUsageDay() {
    final today = _todayKey();
    if (_usageDate == today) return;
    _usageDate = today;
    _usageChars = 0;
    _usageRequests = 0;
    _persistUsage();
  }

  /// Reserves one request against the daily budget. False when over budget.
  bool tryReserveAiRequest() {
    _rollUsageDay();
    if (aiQuotaExceeded) return false;
    _usageRequests += 1;
    _persistUsage();
    return true;
  }

  void recordAiUsage({required int inputChars, required int outputChars}) {
    _rollUsageDay();
    _usageChars += inputChars + outputChars;
    _persistUsage();
  }

  void _persistUsage() {
    _prefs.setString(_aiUsageDateKey, _usageDate);
    _prefs.setInt(_aiUsageCharsKey, _usageChars);
    _prefs.setInt(_aiUsageRequestsKey, _usageRequests);
    notifyListeners();
  }

  static const _cacheKey = 'summary.cache.v2';

  static const defaultBaseUrl = 'https://integrate.api.nvidia.com/v1';
  static const legacyBuiltinBaseUrl = 'https://ollama.com/v1';
  static const legacyBuiltinModel = 'gemma4';
  static const defaultModel = 'nvidia/nemotron-3-nano-omni-30b-a3b-reasoning';
  static const cacheTtl = Duration(hours: 6);

  final SharedPreferences _prefs;
  bool _enabled;
  String _baseUrl;

  /// Non-empty only when the user saved a custom API key.
  /// Nullable so hot reload after field renames does not crash on stale instances.
  String? _customApiKey;
  String _model;
  bool _useCustomConfig;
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

  static const _builtinApiKey = String.fromEnvironment('NAVO_NVIDIA_API_KEY');

  bool get hasBuiltinCredential => _builtinApiKey.trim().isNotEmpty;

  String get effectiveApiKey {
    if (_useCustomConfig && apiKey.isNotEmpty) return apiKey;
    return normalizedApiBaseUrl(baseUrl) == defaultBaseUrl
        ? _builtinApiKey.trim()
        : '';
  }

  static String? normalizedApiBaseUrl(String value) {
    final uri = Uri.tryParse(value.trim());
    if (uri == null ||
        (uri.scheme != 'https' && uri.scheme != 'http') ||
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
    if (endpoint == null ||
        name.isEmpty ||
        (key.isEmpty &&
            (endpoint != defaultBaseUrl || !hasBuiltinCredential))) {
      return false;
    }
    _baseUrl = endpoint;
    _model = name;
    _customApiKey = key.isEmpty ? null : key;
    _useCustomConfig = true;
    _prefs.setString(_baseUrlKey, endpoint);
    _prefs.setString(_modelKey, name);
    if (key.isEmpty) {
      _prefs.remove(_apiKeyKey);
    } else {
      _prefs.setString(_apiKeyKey, key);
    }
    _prefs.setBool(_useCustomConfigKey, true);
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
  bool get isConfigured => _enabled && hasConfiguration;

  set enabled(bool value) {
    if (_enabled == value) return;
    _enabled = value;
    _prefs.setBool(_enabledKey, value);
    notifyListeners();
  }

  set useCustomConfig(bool value) {
    if (_useCustomConfig == value) return;
    _useCustomConfig = value;
    _prefs.setBool(_useCustomConfigKey, value);
    notifyListeners();
  }

  set baseUrl(String value) {
    final next = value.trim().replaceAll(RegExp(r'/+$'), '');
    final resolved = next.isEmpty ? defaultBaseUrl : next;
    final changed = _baseUrl != resolved;
    if (!changed && _enabled) return;
    if (changed) {
      _baseUrl = resolved;
      _prefs.setString(_baseUrlKey, _baseUrl);
    }
    // Editing endpoint settings has always re-enabled a valid summary setup.
    // Keep that behavior now that [isConfigured] also checks [enabled].
    if (!_enabled) {
      _enabled = true;
      _prefs.setBool(_enabledKey, true);
    }
    notifyListeners();
  }

  /// Saves a custom API key. Pass empty to clear it.
  set apiKey(String value) {
    final next = value.trim();
    if (next.isEmpty) {
      if (_customApiKey == null) return;
      _customApiKey = null;
      _prefs.remove(_apiKeyKey);
      notifyListeners();
      return;
    }
    if (_customApiKey == next) return;
    _customApiKey = next;
    _prefs.setString(_apiKeyKey, next);
    if (!_enabled) {
      _enabled = true;
      _prefs.setBool(_enabledKey, true);
    }
    notifyListeners();
  }

  set model(String value) {
    final next = value.trim();
    if (_model == next) return;
    _model = next.isEmpty ? defaultModel : next;
    _prefs.setString(_modelKey, _model);
    notifyListeners();
  }

  void restoreDefaults() {
    _enabled = false;
    _baseUrl = defaultBaseUrl;
    _customApiKey = null;
    _model = defaultModel;
    _useCustomConfig = false;
    _prefs.setBool(_enabledKey, false);
    _prefs.setString(_baseUrlKey, _baseUrl);
    _prefs.remove(_apiKeyKey);
    _prefs.setString(_modelKey, _model);
    _prefs.setBool(_useCustomConfigKey, false);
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
