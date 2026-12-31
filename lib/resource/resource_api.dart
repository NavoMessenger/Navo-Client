//
//  resource_api.dart
//
//  Supabase REST adapter for the resource plaza + group promotion backend.
//  Configured at runtime; when not configured the app runs fully offline
//  with the local catalog/queue.
//

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:flutter/foundation.dart';

import 'resource_catalog.dart';

/// 服务端要求先完成验证码（触发频率/突发上限时）。
class ChallengeRequiredException implements Exception {
  const ChallengeRequiredException();
}

class ResourceApi {
  ResourceApi._();

  @visibleForTesting
  static http.Client? reportTransport;

  static List<ResourceEntry>? _legacyCatalog;
  static List<ResourceCategory> _legacyCategories = const [];

  // Build-time backend config via --dart-define; empty = offline mode.
  static const _envBaseUrl = String.fromEnvironment(
    'NAVO_RESOURCE_URL',
    defaultValue: 'https://jvqrqmbinwzdbxvyrvlz.supabase.co',
  );
  static const _envAnonKey = String.fromEnvironment(
    'NAVO_RESOURCE_ANON_KEY',
    defaultValue: 'sb_publishable__VX5h9iIUbmuCu1LhST41w_eSfT-0tt',
  );

  static String? _baseUrl = _nonEmpty(
    _envBaseUrl,
  )?.replaceAll(RegExp(r'/+$'), '');
  static String? _anonKey = _nonEmpty(_envAnonKey);

  static String? _nonEmpty(String? value) {
    final trimmed = value?.trim();
    return trimmed == null || trimmed.isEmpty ? null : trimmed;
  }

  static String? _deviceId;
  static String? _deviceSecret;

  /// Set after a successful Telegram login; used to bind submissions to the
  /// owner so review results can be DM'd by the bot.
  static int? currentTgUserId;

  /// 推广 Bot 用户名：一条链接完成 open + install + join 归因。
  static const promoBotUsername = 'hisou_bot';

  static bool get isConfigured => _baseUrl != null && _anonKey != null;

  /// Base Supabase URL (used to build referral short links).
  static String? get baseUrl => _baseUrl;

  /// Supabase anon key（Owner Ads 等其它模块复用同一后端）。
  static String? get anonKey => _anonKey;

  static String? get deviceId => _deviceId;

  static String? get deviceSecret => _deviceSecret;

  static void configure({String? baseUrl, String? anonKey}) {
    _baseUrl = _nonEmpty(baseUrl)?.replaceAll(RegExp(r'/+$'), '');
    _anonKey = _nonEmpty(anonKey);
    _legacyCatalog = null;
    _legacyCategories = const [];
  }

  /// 服务端签发设备身份：后续 RPC 请求头自动携带。
  static void configureDevice({String? deviceId, String? deviceSecret}) {
    _deviceId = deviceId?.trim();
    _deviceSecret = deviceSecret?.trim();
  }

  static bool get hasDevice =>
      _deviceId != null &&
      _deviceId!.isNotEmpty &&
      _deviceSecret != null &&
      _deviceSecret!.isNotEmpty;

  static String referralShortUrl(String token) =>
      '$_baseUrl/functions/v1/referral?token=$token';

  static Uri _uri(String path) => Uri.parse('$_baseUrl/rest/v1/$path');

  static Uri _functionUri(String name) =>
      Uri.parse('$_baseUrl/functions/v1/$name');

  static Map<String, String> _headers({String? clientId}) => {
    'apikey': _anonKey!,
    'Authorization': 'Bearer $_anonKey',
    'Content-Type': 'application/json',
    'Accept': 'application/json',
    if (clientId != null && clientId.isNotEmpty) 'x-client-id': clientId,
    if (hasDevice) 'x-device-id': _deviceId!,
    if (hasDevice) 'x-device-secret': _deviceSecret!,
  };

  /// 触发频率/突发上限时需要先完成验证码。
  static const challengeRequired = 'challenge_required';

  /// 注册设备（服务端签发身份），返回 device_id + device_secret。
  static Future<({String deviceId, String deviceSecret})?> registerDevice({
    required String fingerprint,
    String platform = '',
    String appVersion = '',
  }) async {
    if (!isConfigured) return null;
    try {
      final response = await http
          .post(
            _functionUri('device/register'),
            headers: _headers(),
            body: jsonEncode({
              'fingerprint': fingerprint,
              'platform': platform,
              'app_version': appVersion,
            }),
          )
          .timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) return null;
      final raw = jsonDecode(response.body);
      if (raw is! Map<String, dynamic> ||
          raw['ok'] != true ||
          raw['device_id'] is! String) {
        return null;
      }
      return (
        deviceId: raw['device_id'] as String,
        deviceSecret: (raw['device_secret'] as String?) ?? '',
      );
    } catch (_) {
      return null;
    }
  }

  static Future<
    ({
      List<ResourceEntry> entries,
      List<ResourceCategory> categories,
      List<ResourceEntry> promoted,
      bool hasMore,
    })?
  >
  _fetchLegacyCatalogPage({
    required int offset,
    required int limit,
    String? category,
    required String query,
    required bool recommendedOnly,
  }) async {
    try {
      if (_legacyCatalog == null) {
        final raw = await _rpc('get_catalog', {'p_since': 0});
        if (raw is! Map<String, dynamic> || raw['entries'] is! List) {
          return null;
        }
        _legacyCatalog = [
          for (final item in raw['entries'] as List)
            if (item is Map)
              ResourceEntry.fromJson(Map<String, dynamic>.from(item)),
        ];
        _legacyCategories = [
          if (raw['categories'] is List)
            for (final item in raw['categories'] as List)
              if (item is Map)
                ResourceCategory.fromJson(Map<String, dynamic>.from(item)),
        ];
      }
      final q = query.trim().toLowerCase();
      final filtered = [
        for (final e in _legacyCatalog!)
          if ((category == null || e.category == category) &&
              (!recommendedOnly || e.recommended) &&
              (q.isEmpty ||
                  e.title.toLowerCase().contains(q) ||
                  e.username.toLowerCase().contains(q) ||
                  e.description.toLowerCase().contains(q) ||
                  e.tags.any((tag) => tag.toLowerCase().contains(q))))
            e,
      ];
      final start = offset.clamp(0, filtered.length);
      final end = (start + limit).clamp(0, filtered.length);
      return (
        entries: filtered.sublist(start, end),
        categories: offset == 0
            ? _legacyCategories
            : const <ResourceCategory>[],
        promoted: offset == 0
            ? _legacyCatalog!.where((e) => e.promoted).toList()
            : const <ResourceEntry>[],
        hasMore: end < filtered.length,
      );
    } catch (_) {
      return null;
    }
  }

  static Future<Object?> _rpc(
    String fn,
    Map<String, Object?> params, {
    String? clientId,
    http.Client? transport,
  }) async {
    final post = transport?.post ?? http.post;
    final response = await post(
      _uri('rpc/$fn'),
      headers: _headers(clientId: clientId),
      body: jsonEncode(params),
    ).timeout(const Duration(seconds: 12));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      if (response.body.contains(challengeRequired)) {
        throw const ChallengeRequiredException();
      }
      throw StateError('$fn: HTTP ${response.statusCode} ${response.body}');
    }
    final decoded = jsonDecode(response.body);
    if (decoded is Map<String, dynamic> &&
        decoded['ok'] == false &&
        decoded['error'] == challengeRequired) {
      throw const ChallengeRequiredException();
    }
    return decoded;
  }

  /// 公开 RPC 包装：供同后端其它模块（Owner Ads）复用鉴权/限流约定。
  static Future<Object?> callRpc(
    String fn,
    Map<String, Object?> params, {
    String? clientId,
  }) {
    return _rpc(fn, params, clientId: clientId);
  }

  /// Stable JSON boundary for feature-specific Edge Functions. Authentication
  /// headers stay centralized here, so feature clients never handle device
  /// secrets or provider credentials themselves.
  static Future<Object?> callFunction(
    String path,
    Map<String, Object?> body, {
    String? clientId,
    String? accessToken,
    Duration timeout = const Duration(seconds: 75),
    Uint8List? attachment,
  }) async {
    if (!isConfigured) throw StateError('backend_not_configured');
    final normalized = path.replaceFirst(RegExp(r'^/+'), '');
    final metadata = jsonEncode(body);
    // Length-prefixed JSON keeps the binary outside the base64/JSON heap.
    Uint8List? payload;
    if (attachment != null) {
      final header = utf8.encode(metadata);
      payload = Uint8List(4 + header.length + attachment.length);
      ByteData.sublistView(payload).setUint32(0, header.length);
      payload.setRange(4, 4 + header.length, header);
      payload.setRange(4 + header.length, payload.length, attachment);
    }
    final response = await http
        .post(
          _functionUri(normalized),
          headers: {
            ..._headers(clientId: clientId),
            if (attachment != null) 'Content-Type': 'application/octet-stream',
            if (accessToken != null && accessToken.isNotEmpty)
              'Authorization': 'Bearer $accessToken',
          },
          body: payload ?? metadata,
        )
        .timeout(timeout);
    final decoded = jsonDecode(response.body);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      if (decoded is Map && decoded['error'] != null) {
        throw StateError('${decoded['error']}');
      }
      throw StateError('$normalized: HTTP ${response.statusCode}');
    }
    return decoded;
  }

  /// Exchanges a Telegram Login Widget payload for a Supabase session.
  /// [fields] must contain id/auth_date/hash (plus optional profile fields).
  /// Returns a real GoTrue session (pass to supabase auth setSession).
  static Future<
    ({
      String token,
      String refreshToken,
      int expiresAt,
      int tgUserId,
      String username,
    })?
  >
  loginWithTelegram(Map<String, Object?> fields) async {
    if (!isConfigured) return null;
    try {
      final response = await http
          .post(
            _functionUri('auth-telegram'),
            headers: _headers(),
            body: jsonEncode(fields),
          )
          .timeout(const Duration(seconds: 12));
      if (response.statusCode != 200) return null;
      final raw = jsonDecode(response.body);
      if (raw is! Map<String, dynamic> ||
          raw['ok'] != true ||
          raw['access_token'] is! String) {
        return null;
      }
      currentTgUserId = (raw['tg_user_id'] as num?)?.toInt();
      return (
        token: raw['access_token'] as String,
        refreshToken: (raw['refresh_token'] as String?) ?? '',
        expiresAt: (raw['expires_at'] as num?)?.toInt() ?? 0,
        tgUserId: currentTgUserId ?? 0,
        username: (raw['username'] as String?) ?? '',
      );
    } catch (_) {
      return null;
    }
  }

  /// Starts an owner-identity binding: creates a one-time code + t.me link.
  /// The user presses "Start" in the bot chat to confirm ownership.
  static Future<({String code, String url})?> startOwnerBinding({
    required String clientId,
  }) async {
    if (!isConfigured) return null;
    try {
      final response = await http
          .post(
            _functionUri('auth-telegram/bind_start'),
            headers: _headers(),
            body: jsonEncode({'client_id': clientId}),
          )
          .timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) return null;
      final raw = jsonDecode(response.body);
      if (raw is! Map<String, dynamic> || raw['ok'] != true) return null;
      final code = (raw['code'] as String?) ?? '';
      if (code.isEmpty) return null;
      return (code: code, url: (raw['url'] as String?) ?? '');
    } catch (_) {
      return null;
    }
  }

  /// Polls a binding: 'pending' while waiting, 'confirmed'/'expired' when done.
  /// On confirmation the response carries a real GoTrue session.
  static Future<
    ({
      String status,
      String? token,
      String? refreshToken,
      int? expiresAt,
      int? tgUserId,
      String? username,
    })?
  >
  checkOwnerBinding({required String code, required String clientId}) async {
    if (!isConfigured) return null;
    try {
      final response = await http
          .post(
            _functionUri('auth-telegram/bind_check'),
            headers: _headers(),
            body: jsonEncode({'code': code, 'client_id': clientId}),
          )
          .timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) return null;
      final raw = jsonDecode(response.body);
      if (raw is! Map<String, dynamic> || raw['ok'] != true) return null;
      final hasToken =
          raw['access_token'] is String &&
          (raw['access_token'] as String).isNotEmpty;
      final status =
          (raw['status'] as String?) ?? (hasToken ? 'confirmed' : 'pending');
      return (
        status: status,
        token: raw['access_token'] as String?,
        refreshToken: raw['refresh_token'] as String?,
        expiresAt: (raw['expires_at'] as num?)?.toInt(),
        tgUserId: (raw['tg_user_id'] as num?)?.toInt(),
        username: (raw['username'] as String?) ?? '',
      );
    } catch (_) {
      return null;
    }
  }

  /// Fetches one bounded, server-filtered catalog page. Null means failure;
  /// an empty page is a valid end-of-results response.
  static Future<
    ({
      List<ResourceEntry> entries,
      List<ResourceCategory> categories,
      List<ResourceEntry> promoted,
      bool hasMore,
    })?
  >
  fetchCatalogPage({
    required int offset,
    int limit = 24,
    String? category,
    String query = '',
    bool recommendedOnly = false,
  }) async {
    if (!isConfigured) return null;
    try {
      final raw = await _rpc('get_catalog_page', {
        'p_offset': offset,
        'p_limit': limit,
        'p_category': category,
        'p_query': query,
        'p_recommended_only': recommendedOnly,
      });
      if (raw is! Map<String, dynamic>) return null;
      final list = raw['entries'];
      final catList = raw['categories'];
      if (list is! List) return null;
      return (
        entries: [
          for (final item in list)
            if (item is Map)
              ResourceEntry.fromJson(Map<String, dynamic>.from(item)),
        ],
        categories: [
          if (catList is List)
            for (final item in catList)
              if (item is Map)
                ResourceCategory.fromJson(Map<String, dynamic>.from(item)),
        ],
        promoted: [
          if (raw['promoted'] is List)
            for (final item in raw['promoted'] as List)
              if (item is Map)
                ResourceEntry.fromJson(Map<String, dynamic>.from(item)),
        ],
        hasMore: raw['has_more'] == true,
      );
    } on StateError catch (error) {
      // During a staggered rollout the old backend may not have this RPC.
      // A network failure or an error in an installed RPC never triggers it.
      if (error.toString().contains('HTTP 404')) {
        return _fetchLegacyCatalogPage(
          offset: offset,
          limit: limit,
          category: category,
          query: query,
          recommendedOnly: recommendedOnly,
        );
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Resolves recent items and deep links without loading unrelated entries.
  static Future<List<ResourceEntry>?> fetchCatalogEntriesBySlugs(
    List<String> slugs,
  ) async {
    if (!isConfigured || slugs.isEmpty) return const [];
    try {
      final raw = await _rpc('get_catalog_entries_by_slugs', {
        'p_slugs': slugs.take(20).toList(),
      });
      if (raw is! List) return null;
      return [
        for (final item in raw)
          if (item is Map)
            ResourceEntry.fromJson(Map<String, dynamic>.from(item)),
      ];
    } on StateError catch (error) {
      if (!error.toString().contains('HTTP 404')) return null;
      await _fetchLegacyCatalogPage(
        offset: 0,
        limit: 1,
        query: '',
        recommendedOnly: false,
      );
      final wanted = slugs.map((slug) => slug.toLowerCase()).toSet();
      return _legacyCatalog
          ?.where((entry) => wanted.contains(entry.id.toLowerCase()))
          .toList();
    } catch (_) {
      return null;
    }
  }

  static Future<bool> reportEvent({
    required int entryDbId,
    String? token,
    String eventType = 'view',
    String? clientId,
    String? challengeToken,
  }) async {
    if (!isConfigured || entryDbId <= 0) return false;
    try {
      final result = await _rpc(
        'report_event',
        {
          'p_entry_id': entryDbId,
          'p_token': token,
          'p_event_type': eventType,
          'p_client_id': clientId ?? '',
          if (challengeToken != null && challengeToken.isNotEmpty)
            'p_challenge_token': challengeToken,
        },
        clientId: clientId,
        transport: reportTransport,
      );
      return result is! Map || result['ok'] != false;
    } catch (error) {
      debugPrint('Resource report_event failed (${error.runtimeType})');
      return false;
    }
  }

  /// Returns null when the fetch failed (caller keeps local state); an empty
  /// list means the server successfully returned no submissions.
  static Future<List<Map<String, dynamic>>?> fetchMySubmissions({
    String? clientId,
    int? ownerTg,
  }) async {
    if (!isConfigured) return null;
    try {
      final raw = await _rpc('get_my_submissions', {
        'p_client_id': clientId ?? '',
        'p_owner_tg': ownerTg,
      }, clientId: clientId);
      if (raw is! List) return null;
      return [
        for (final item in raw)
          if (item is Map) Map<String, dynamic>.from(item),
      ];
    } catch (_) {
      return null;
    }
  }

  /// 查询当前 Telegram 账号是否已在服务端绑定群主身份（跨设备恢复用）。
  static Future<
    ({bool bound, int? tgUserId, String username, String displayName})?
  >
  fetchOwnerBinding({required int tgUserId, String? clientId}) async {
    if (!isConfigured) return null;
    try {
      final raw = await _rpc('get_owner_binding', {
        'p_tg_user_id': tgUserId,
      }, clientId: clientId);
      if (raw is! Map<String, dynamic>) return null;
      return (
        bound: raw['bound'] == true,
        tgUserId: (raw['tg_user_id'] as num?)?.toInt(),
        username: (raw['username'] as String?) ?? '',
        displayName: (raw['display_name'] as String?) ?? '',
      );
    } catch (_) {
      return null;
    }
  }

  /// 全局解绑（服务端清 bound_at，其他设备同账号同步失效）。
  static Future<bool> unbindOwner({
    required int tgUserId,
    required String token,
    String? clientId,
  }) async {
    if (!isConfigured) return false;
    final response = await http
        .post(
          _uri('rpc/unbind_owner'),
          headers: {
            ..._headers(clientId: clientId),
            'Authorization': 'Bearer $token',
          },
          body: jsonEncode({'p_tg_user_id': tgUserId}),
        )
        .timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) return false;
    final raw = jsonDecode(response.body);
    return raw is Map && raw['ok'] == true;
  }

  /// 实时复核本人已收录资源的管理员权限、资料、人数及头像。
  static Future<String> refreshEntryAvatar({
    required int entryDbId,
    int? ownerTg,
    String? clientId,
  }) async {
    if (!isConfigured || entryDbId <= 0) return 'failed';
    try {
      final response = await http
          .post(
            _functionUri('resource-refresh/manual'),
            headers: _headers(clientId: clientId),
            body: jsonEncode({
              'entry_id': entryDbId,
              'owner_tg': ownerTg ?? currentTgUserId,
            }),
          )
          .timeout(const Duration(seconds: 30));
      final raw = jsonDecode(response.body);
      if (raw is! Map<String, dynamic>) return 'failed';
      if (raw['ok'] == true) return 'ok';
      if (raw['error'] == 'bot_not_admin' ||
          raw['error'] == 'bot_not_in_chat') {
        return 'bot_required';
      }
      return 'failed';
    } catch (_) {
      return 'failed';
    }
  }

  /// 服务端用户活动：最近查看（按设备 + 群主身份隔离）。
  static Future<List<String>?> fetchMyActivity({
    String? clientId,
    int? ownerTg,
  }) async {
    if (!isConfigured) return null;
    try {
      final raw = await _rpc('get_my_activity', {
        'p_client_id': clientId ?? '',
        'p_owner_tg': ownerTg ?? 0,
      }, clientId: clientId);
      if (raw is! Map<String, dynamic>) return null;
      List<String> asList(Object? v) => [
        for (final x in v is List ? v : const <Object?>[])
          if (x is String) x,
      ];
      return asList(raw['recent']);
    } catch (_) {
      return null;
    }
  }

  static Future<bool> recordRecentView({
    required int entryDbId,
    String? clientId,
    int? ownerTg,
  }) async {
    if (!isConfigured || entryDbId <= 0) return false;
    try {
      final result = await _rpc(
        'record_recent_view',
        {
          'p_entry_id': entryDbId,
          'p_client_id': clientId ?? '',
          'p_owner_tg': ownerTg ?? 0,
        },
        clientId: clientId,
        transport: reportTransport,
      );
      return result is! Map || result['ok'] != false;
    } catch (error) {
      debugPrint('Resource record_recent_view failed (${error.runtimeType})');
      return false;
    }
  }

  /// 安装来源自动归因（服务端按 Telegram 账号终生一次）。
  static Future<bool> claimInstallByTg({
    required int tgUserId,
    String? clientId,
  }) async {
    if (!isConfigured) return false;
    try {
      final raw = await _rpc('claim_install_by_tg', {
        'p_tg_user_id': tgUserId,
        'p_client_id': clientId ?? '',
      }, clientId: clientId);
      if (raw is Map<String, dynamic> && raw['ok'] == true) {
        return raw['credited'] == true;
      }
    } catch (_) {}
    return false;
  }

  /// 签发数学验证码（触发限流时展示给用户）。
  static Future<({String challengeId, String prompt})?> issueChallenge() async {
    if (!isConfigured) return null;
    try {
      final raw = await _rpc('issue_challenge', {'p_kind': 'math'});
      if (raw is Map<String, dynamic> && raw['ok'] == true) {
        return (
          challengeId: (raw['challenge_id'] as String?) ?? '',
          prompt: (raw['prompt'] as String?) ?? '',
        );
      }
    } catch (_) {}
    return null;
  }

  static Future<String?> solveChallenge({
    required String challengeId,
    required String answer,
  }) async {
    if (!isConfigured) return null;
    try {
      final raw = await _rpc('solve_challenge', {
        'p_challenge_id': challengeId,
        'p_answer': answer,
      });
      if (raw is Map<String, dynamic> && raw['ok'] == true) {
        return raw['token'] as String?;
      }
    } catch (_) {}
    return null;
  }

  static Future<String?> createReferral({
    required int entryDbId,
    String? clientId,
    int? ownerTg,
  }) async {
    if (!isConfigured || entryDbId <= 0) return null;
    try {
      final raw = await _rpc('create_referral', {
        'p_entry_id': entryDbId,
        'p_client_id': clientId ?? '',
        'p_owner_tg': ownerTg ?? 0,
      }, clientId: clientId);
      if (raw is Map<String, dynamic> && raw['ok'] == true) {
        return raw['token'] as String?;
      }
    } catch (_) {}
    return null;
  }

  /// Reuses this client's existing promo token for an entry (avoids hitting
  /// the per-entry token limit by minting a new one on every tap).
  static Future<String?> fetchMyReferral({
    required int entryDbId,
    String? clientId,
    int? ownerTg,
  }) async {
    if (!isConfigured || entryDbId <= 0) return null;
    try {
      final raw = await _rpc('get_my_referral', {
        'p_entry_id': entryDbId,
        'p_client_id': clientId ?? '',
        'p_owner_tg': ownerTg ?? 0,
      }, clientId: clientId);
      if (raw is Map<String, dynamic> && raw['ok'] == true) {
        return raw['token'] as String?;
      }
    } catch (_) {}
    return null;
  }

  static Future<Map<String, dynamic>?> referralMetrics(String token) async {
    if (!isConfigured) return null;
    try {
      final raw = await _rpc('get_referral_metrics', {'p_token': token});
      return raw is Map<String, dynamic> ? raw : null;
    } catch (_) {
      return null;
    }
  }

  /// 实时复核 bot 是否在该聊天且为管理员（bot-verify 边缘函数）。
  /// 返回 null 表示网络失败；否则 {ok, status, hint}。
  static Future<Map<String, dynamic>?> checkBotMembership({
    required int chatId,
  }) async {
    if (!isConfigured || chatId == 0) return null;
    try {
      final response = await http
          .post(
            _functionUri('bot-verify/check'),
            headers: _headers(),
            body: jsonEncode({'chat_id': chatId}),
          )
          .timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) return null;
      final raw = jsonDecode(response.body);
      return raw is Map<String, dynamic> ? raw : null;
    } catch (_) {
      return null;
    }
  }

  /// 实时复核提交账号是否为该聊天的创建者（bot-verify check-owner）。
  /// 通过后服务端写入 chat_owners，submit_submission 据此强制校验。
  static Future<Map<String, dynamic>?> checkOwner({
    required int chatId,
    required int ownerTg,
  }) async {
    if (!isConfigured || chatId == 0 || ownerTg == 0) return null;
    try {
      final response = await http
          .post(
            _functionUri('bot-verify/check-owner'),
            headers: _headers(),
            body: jsonEncode({'chat_id': chatId, 'owner_tg': ownerTg}),
          )
          .timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) return null;
      final raw = jsonDecode(response.body);
      return raw is Map<String, dynamic> ? raw : null;
    } catch (_) {
      return null;
    }
  }

  /// 批量上报 TDLib 校验结果（真实成员数/在线数/最近消息/可达性）。
  /// 服务端限速：每设备每日 ≤100 条。
  static Future<Map<String, dynamic>?> reportEntryVerification({
    required List<Map<String, Object?>> items,
    String? clientId,
  }) async {
    if (!isConfigured || items.isEmpty) return null;
    try {
      final raw = await _rpc('report_entry_verification', {
        'p_items': items,
        'p_client_id': clientId ?? '',
      }, clientId: clientId);
      return raw is Map<String, dynamic> ? raw : null;
    } catch (_) {
      return null;
    }
  }
}

/// Link that opens hisou_bot with the submission flow prefilled for a chat
/// username (channels / groups / bots all submit through the bot now).
String botSubmitLink([String username = '']) {
  final uname = username.trim();
  final prefill = uname.isNotEmpty && !uname.startsWith('entry-')
      ? 'submit_${Uri.encodeComponent(uname)}'
      : '';
  return prefill.isEmpty
      ? 'https://navo.social/${ResourceApi.promoBotUsername}'
      : 'https://navo.social/${ResourceApi.promoBotUsername}?start=$prefill';
}

/// Open an already listed chat's refresh flow; the Bot validates ownership.
String botRefreshLink(int chatId) =>
    'https://navo.social/${ResourceApi.promoBotUsername}?start=refresh_$chatId';
