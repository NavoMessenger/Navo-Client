//
//  resource_controller.dart
//
//  State for the resource plaza + group promotion plan: catalog, favorites,
//  local popularity stats and the pending listing queue (persisted per
//  device; a future backend can sync the queue).
//

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../auth/me_profile_cache.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import 'owner_auto_verification.dart';
import 'owner_session_store.dart';
import 'resource_api.dart';
import 'resource_catalog.dart';

class ResourceSubmission {
  const ResourceSubmission({
    required this.chatId,
    required this.title,
    this.username = '',
    this.category = ResourceCategories.community,
    this.description = '',
    required this.createdAt,
    this.status = 'pending',
    this.reviewNote,
    this.entryId,
    this.kind,
    this.inviteLink,
    this.metrics,
  });

  final int chatId;
  final String title;
  final String username;
  final String category;
  final String description;
  final int createdAt;

  /// 'pending' → waiting for curation, 'listed' → accepted.
  final String status;
  final String? reviewNote;

  /// Backend entry id once the submission is approved (for promo links).
  final int? entryId;

  /// 'group' | 'channel' | 'bot'（未收录时按 username 推断）。
  final String? kind;

  final String? inviteLink;

  /// 推广效果指标（仅已收录条目有值）：打开/浏览/加入/安装/得分/等级。
  final Map<String, dynamic>? metrics;

  Map<String, dynamic> toJson() => {
    'chatId': chatId,
    'title': title,
    'username': username,
    'category': category,
    'description': description,
    'createdAt': createdAt,
    'status': status,
    'reviewNote': reviewNote,
    'entryId': entryId,
    'kind': kind,
    'inviteLink': inviteLink,
    'metrics': metrics,
  };

  static ResourceSubmission fromJson(
    Map<String, dynamic> json,
  ) => ResourceSubmission(
    chatId: json['chatId'] is num ? (json['chatId'] as num).toInt() : 0,
    title: (json['title'] as String?)?.trim() ?? '',
    username: (json['username'] as String?)?.trim() ?? '',
    category:
        (json['category'] as String?)?.trim() ?? ResourceCategories.community,
    description: (json['description'] as String?)?.trim() ?? '',
    createdAt: json['createdAt'] is num
        ? (json['createdAt'] as num).toInt()
        : 0,
    status: (json['status'] as String?)?.trim() ?? 'pending',
    reviewNote: (json['reviewNote'] as String?)?.trim(),
    entryId: json['entryId'] is num ? (json['entryId'] as num).toInt() : null,
    kind: (json['kind'] as String?)?.trim(),
    inviteLink: (json['inviteLink'] as String?)?.trim(),
    metrics: json['metrics'] is Map<String, dynamic>
        ? Map<String, dynamic>.from(json['metrics'] as Map)
        : null,
  );
}

enum OwnerBindingStatus { pending, confirmed, expired, failed, mismatch }

class ResourceController extends ChangeNotifier {
  ResourceController._()
    : _activeSlot = (() => TdClient.shared.activeSlot),
      _readUserId = null;

  @visibleForTesting
  ResourceController.forTesting({
    required SharedPreferences prefs,
    required int Function() activeSlot,
    Future<int?> Function()? currentUserId,
  }) : // Public names keep the testing seam usable outside this library.
       // ignore: prefer_initializing_formals
       _prefs = prefs,
       // ignore: prefer_initializing_formals
       _activeSlot = activeSlot,
       _readUserId = currentUserId;

  final int Function() _activeSlot;
  final Future<int?> Function()? _readUserId;
  StreamSubscription<int>? _accountChanges;
  int _accountGeneration = 0;
  bool _bindingLoaded = false;
  bool _submissionsLoaded = false;
  bool _disposed = false;

  /// Account identity switches synchronously; resource content stays lazy.
  void initialize(SharedPreferences prefs, {Stream<int>? accountChanges}) {
    if (_accountChanges != null) return;
    _prefs = prefs;
    _activateAccount(_activeSlot());
    _accountChanges = (accountChanges ?? TdClient.shared.onActiveClientChanged)
        .listen((_) => _activateAccount(_activeSlot()));
  }

  bool _isCurrentAccount(int generation) =>
      !_disposed && generation == _accountGeneration && _slot == _activeSlot();

  Future<void> ensureIdentityLoaded() async {
    _prefs ??= await SharedPreferences.getInstance();
    if (_accountSlot != _activeSlot()) {
      _activateAccount(_activeSlot());
    } else if (!_bindingLoaded) {
      _loadBinding(_prefs!);
      _bindingLoaded = true;
    }
  }

  static final ResourceController shared = ResourceController._();

  static const _clientIdKey = 'navo.resource.clientId.v1';
  static const _deviceIdKey = 'navo.resource.deviceId.v1';
  static const _deviceSecretKey = 'navo.resource.deviceSecret.v1';
  static const _deviceInstallKey = 'navo.resource.deviceInstall.v1';
  static const _verifiedAtKey = 'navo.resource.verifiedAt.v1';

  // 旧版（按设备）键，升级时一次性迁移到当前登录账号的分桶。
  static const _legacyKeys = <String, String>{
    'navo.resource.views.v1': 'views.v1',
    'navo.resource.joins.v1': 'joins.v1',
    'navo.resource.submissions.v1': 'submissions.v1',
    'navo.resource.session.v1': 'session.v1',
    'navo.resource.bindingCode.v1': 'bindingCode.v1',
    'navo.resource.bindingUrl.v1': 'bindingUrl.v1',
    'navo.resource.recentOrder.v1': 'recentOrder.v1',
  };

  SharedPreferences? _prefs;
  int? _accountSlot;
  bool _loaded = false;
  Future<void>? _loadInFlight;
  int? _loadInFlightSlot;
  // 资源目录完全来自服务端：初始为空，远程返回前不展示任何本地占位。
  List<ResourceEntry> _catalog = const [];
  final Map<String, ResourceEntry> _knownEntries = {};
  List<ResourceEntry> _promoted = const [];
  String? _catalogCategory;
  String _catalogQuery = '';
  bool _catalogRecommendedOnly = true;
  bool _catalogHasMore = false;
  int _catalogGeneration = 0;
  bool _catalogLoading = false;
  bool _catalogFailed = false;
  final Map<String, int> _views = {};
  final Map<String, int> _joins = {};
  final List<String> _recentOrder = [];
  final List<ResourceSubmission> _submissions = [];
  final Map<String, int> _verifiedAt = {};
  List<ResourceCategory> _categories = const [];
  String? _clientId;

  /// 每次会话最多校验的条目数（searchPublicChat 高频会触发 Telegram 429，
  /// 头像解析已限量，后台校验必须更保守）。
  static const _verifyBatchLimit = 8;

  /// 同一条目两次校验的最小间隔（7 天）。
  static const _verifyStaleMs = 7 * 24 * 60 * 60 * 1000;

  // Owner identity binding (real GoTrue session from auth-telegram).
  String? _code;
  String? _url;
  String? _boundTgUserId;
  String? _boundUsername;
  final _automaticBinding = OwnerAutoVerification();

  /// 当前登录账号槽位（多账号数据相互隔离）。
  int get _slot => _accountSlot ?? _activeSlot();

  String _ns(String base) => 'navo.resource.$_slot.$base';

  String get _viewsKey => _ns('views.v1');
  String get _joinsKey => _ns('joins.v1');
  String get _subsKey => _ns('submissions.v1');
  String get _sessionKey => _ns('session.v1');
  String get _bindingCodeKey => _ns('bindingCode.v1');
  String get _bindingUrlKey => _ns('bindingUrl.v1');
  String get _recentOrderKey => _ns('recentOrder.v1');

  Future<String> _ensureClientId() async {
    _prefs ??= await SharedPreferences.getInstance();
    if (_clientId != null) return _clientId!;
    final prefs = _prefs!;
    var id = prefs.getString(_clientIdKey);
    if (id == null || id.isEmpty) {
      id = _randomId();
      await prefs.setString(_clientIdKey, id);
    }
    _clientId = id;
    return id;
  }

  /// Stable per-device anonymous id used by the backend for submissions,
  /// attribution and binding.
  Future<String> getOrCreateClientId() => _ensureClientId();

  String _randomId() {
    final rand = math.Random.secure();
    final parts = List.generate(
      4,
      (_) => rand.nextInt(0xFFFFFFFF).toRadixString(16).padLeft(8, '0'),
    );
    return parts.join('-');
  }

  Future<void> ensureLoaded() {
    final activeSlot = _activeSlot();
    if (_accountSlot != null && _accountSlot != activeSlot) {
      return reloadForAccount(activeSlot);
    }
    if (_loaded) return Future<void>.value();
    _accountSlot ??= activeSlot;
    final slot = _slot;
    if (_loadInFlightSlot == slot && _loadInFlight != null) {
      return _loadInFlight!;
    }
    late final Future<void> inFlight;
    inFlight = _loadOnce(slot, _accountGeneration).whenComplete(() {
      if (identical(_loadInFlight, inFlight)) {
        _loadInFlight = null;
        _loadInFlightSlot = null;
      }
    });
    _loadInFlight = inFlight;
    _loadInFlightSlot = slot;
    return inFlight;
  }

  Future<void> _loadOnce(int accountSlot, int accountGeneration) async {
    _prefs ??= await SharedPreferences.getInstance();
    if (!_isCurrentAccount(accountGeneration)) return;
    final prefs = _prefs!;
    _migrateLegacyKeys(prefs);
    _views.addAll(_readIntMap(prefs, _viewsKey));
    _joins.addAll(_readIntMap(prefs, _joinsKey));
    final recentRaw = prefs.getString(_recentOrderKey);
    if (recentRaw != null && recentRaw.isNotEmpty) {
      try {
        final decoded = jsonDecode(recentRaw);
        if (decoded is List) {
          _recentOrder.addAll([
            for (final x in decoded)
              if (x is String && x.isNotEmpty) x,
          ]);
        }
      } catch (_) {}
    }
    _loadSubmissions(prefs);
    _loadVerifiedAt(prefs);
    if (!_bindingLoaded) {
      _loadBinding(prefs);
      _bindingLoaded = true;
    }
    // Shared API configuration is available before any page is loaded.
    await ensureDevice();
    if (!_isCurrentAccount(accountGeneration)) return;
    if (ResourceApi.isConfigured) {
      // 完全在线获取：进入加载态（界面显示 loading，不展示本地占位），
      // 服务端为唯一数据源——即使返回空也以服务端为准。
      _catalogLoading = true;
      _catalogFailed = false;
      notifyListeners();
      final generation = ++_catalogGeneration;
      final remote = await ResourceApi.fetchCatalogPage(
        offset: 0,
        category: _catalogCategory,
        query: _catalogQuery,
        recommendedOnly: _catalogRecommendedOnly,
      );
      if (!_isCurrentAccount(accountGeneration)) return;
      if (generation == _catalogGeneration) {
        _catalogLoading = false;
        if (remote != null) {
          // 服务端为唯一数据源：即使为空也以服务端为准。
          _catalog = remote.entries;
          _knownEntries.addEntries(
            remote.entries.map((e) => MapEntry(e.id, e)),
          );
          _promoted = remote.promoted;
          _catalogHasMore = remote.hasMore;
          if (remote.categories.isNotEmpty) {
            _categories = remote.categories;
          }
        } else {
          _catalogFailed = true;
        }
      }
    }
    if (!_isCurrentAccount(accountGeneration)) return;
    _loaded = true;
    notifyListeners();
    unawaited(
      _validateBindingWithMe().then((_) {
        if (_isCurrentAccount(accountGeneration)) {
          return _syncBindingFromServer();
        }
      }),
    );
    unawaited(syncActivity());
    unawaited(syncRemoteSubmissions());
    unawaited(_maybeClaimInstall());
    unawaited(verifyVisibleEntries());
    unawaited(_hydrateRecentEntries());
  }

  void _loadSubmissions(SharedPreferences prefs) {
    if (_submissionsLoaded) return;
    _submissionsLoaded = true;
    final raw = prefs.getString(_subsKey);
    if (raw == null || raw.isEmpty) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        _submissions.addAll([
          for (final item in decoded)
            if (item is Map)
              ResourceSubmission.fromJson(Map<String, dynamic>.from(item)),
        ]);
      }
      _dedupeSubmissions();
    } catch (_) {}
  }

  /// Re-query from the server when a chip or search term changes. A generation
  /// token prevents an older, slower response from replacing the new page.
  Future<void> setCatalogFilter({String? category, String query = ''}) async {
    final normalized = query.trim();
    final recommendedOnly = category == null;
    if (_catalogCategory == category &&
        _catalogQuery == normalized &&
        _catalogRecommendedOnly == recommendedOnly) {
      return;
    }
    _catalogCategory = category;
    _catalogQuery = normalized;
    _catalogRecommendedOnly = recommendedOnly;
    _catalog = const [];
    _catalogHasMore = false;
    _catalogFailed = false;
    _catalogLoading = true;
    final generation = ++_catalogGeneration;
    final slot = _slot;
    notifyListeners();
    final remote = await ResourceApi.fetchCatalogPage(
      offset: 0,
      category: category,
      query: normalized,
      recommendedOnly: recommendedOnly,
    );
    if (generation != _catalogGeneration || slot != _slot) return;
    _catalogLoading = false;
    if (remote == null) {
      _catalogFailed = true;
    } else {
      _catalog = remote.entries;
      _knownEntries.addEntries(remote.entries.map((e) => MapEntry(e.id, e)));
      _catalogHasMore = remote.hasMore;
      if (remote.promoted.isNotEmpty) _promoted = remote.promoted;
      if (remote.categories.isNotEmpty) _categories = remote.categories;
    }
    notifyListeners();
  }

  Future<void> loadMoreCatalog() async {
    if (!_loaded || _catalogLoading || !_catalogHasMore) return;
    _catalogLoading = true;
    _catalogFailed = false;
    final generation = _catalogGeneration;
    final slot = _slot;
    final offset = _catalog.length;
    notifyListeners();
    final remote = await ResourceApi.fetchCatalogPage(
      offset: offset,
      category: _catalogCategory,
      query: _catalogQuery,
      recommendedOnly: _catalogRecommendedOnly,
    );
    if (generation != _catalogGeneration || slot != _slot) return;
    _catalogLoading = false;
    if (remote == null) {
      _catalogFailed = true;
    } else {
      final seen = _catalog.map((e) => e.id).toSet();
      _catalog = [..._catalog, ...remote.entries.where((e) => seen.add(e.id))];
      _knownEntries.addEntries(remote.entries.map((e) => MapEntry(e.id, e)));
      _catalogHasMore = remote.hasMore;
    }
    notifyListeners();
  }

  Future<void> _hydrateRecentEntries() async {
    final generation = _accountGeneration;
    final slot = _slot;
    final ids = _recentOrder.take(10).toList();
    final entries = await ResourceApi.fetchCatalogEntriesBySlugs(ids);
    if (!_isCurrentAccount(generation) || slot != _slot || entries == null) {
      return;
    }
    _knownEntries.addEntries(entries.map((e) => MapEntry(e.id, e)));
    notifyListeners();
  }

  void _loadVerifiedAt(SharedPreferences prefs) {
    final raw = prefs.getString(_verifiedAtKey);
    if (raw == null || raw.isEmpty) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        _verifiedAt.clear();
        for (final e in decoded.entries) {
          if (e.key is String && e.value is num) {
            _verifiedAt[e.key as String] = (e.value as num).toInt();
          }
        }
      }
    } catch (_) {}
  }

  /// 安装来源自动归因：服务端按“Bot 里点过哪个群的安装链接”+ 当前登录账号
  /// 自动把安装分记到对应条目（每账号终生一次，服务端去重，零用户操作）。
  Future<void> _maybeClaimInstall() async {
    final generation = _accountGeneration;
    if (!ResourceApi.isConfigured) return;
    final meId = await _currentAccountTgId();
    if (meId == null || !_isCurrentAccount(generation)) return;
    final clientId = await _ensureClientId();
    if (!_isCurrentAccount(generation)) return;
    await ResourceApi.claimInstallByTg(tgUserId: meId, clientId: clientId);
  }

  /// 后台批量校验：用 TDLib 拉取真实成员数/在线数/最近消息时间并上报，
  /// 服务端据此重算质量分、隐藏死群。best-effort，失败静默跳过。
  Future<void> verifyVisibleEntries() async {
    final generation = _accountGeneration;
    if (!ResourceApi.isConfigured) return;
    // 延迟启动，避免与列表头像解析同时抢占 TDLib 查询队列。
    await Future<void>.delayed(const Duration(seconds: 3));
    if (!_isCurrentAccount(generation)) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final candidates = <ResourceEntry>[];
    for (final e in _catalog) {
      if (candidates.length >= _verifyBatchLimit) break;
      if (e.dbId == null || e.dbId! <= 0) continue;
      // 只校验服务端已解析 chat_id 的条目（getChat 按 id 不限流）；
      // 未解析的跳过，等 chat-resolver 补齐。
      if (e.chatId == null || e.chatId! <= 0) continue;
      final last = _verifiedAt[e.id] ?? 0;
      if (now - last < _verifyStaleMs) continue;
      candidates.add(e);
    }
    if (candidates.isEmpty) return;

    final items = <Map<String, Object?>>[];
    var rateLimited = false;
    for (final e in candidates) {
      final v = await _verifyOne(e, generation);
      if (!_isCurrentAccount(generation)) return;
      if (_verifyRateLimited) {
        rateLimited = true;
        break;
      }
      if (v != null) {
        items.add(v);
        if (items.length >= 30) break; // 单次上报上限，服务端每日 100 条。
      }
      await Future<void>.delayed(const Duration(milliseconds: 800));
      if (!_isCurrentAccount(generation)) return;
    }
    if (items.isNotEmpty && !rateLimited) {
      final clientId = await _ensureClientId();
      if (!_isCurrentAccount(generation)) return;
      await ResourceApi.reportEntryVerification(
        items: items,
        clientId: clientId,
      );
    }
    if (!_isCurrentAccount(generation)) return;
    _verifyRateLimited = false;
    // 无论成败都标记已校验，避免每次打开都重试（7 天后自然过期）。
    for (final e in candidates) {
      _verifiedAt[e.id] = now;
    }
    await _prefs?.setString(_verifiedAtKey, jsonEncode(_verifiedAt));
  }

  bool _verifyRateLimited = false;

  /// 单条校验：返回上报载荷；不可达返回 reachable=false。
  Future<Map<String, Object?>?> _verifyOne(
    ResourceEntry e,
    int generation,
  ) async {
    final clientId = TdClient.shared.clientId(_slot) ?? 0;
    Future<Map<String, dynamic>> query(Map<String, dynamic> body) async {
      if (!_isCurrentAccount(generation)) throw StateError('accountChanged');
      final result = await TdClient.shared.queryTo(body, clientId);
      if (!_isCurrentAccount(generation)) throw StateError('accountChanged');
      return result;
    }

    try {
      final chat = await query({
        '@type': 'getChat',
        'chat_id': e.chatId,
      }).timeout(const Duration(seconds: 8));
      final chatId = chat.int64('id');
      if (chatId == null || chatId <= 0) {
        return {'entry_id': e.dbId, 'reachable': false};
      }

      int memberCount =
          chat.integer('member_count') ?? chat.integer('subscriber_count') ?? 0;
      int onlineCount = 0;
      if (e.kind != ResourceKind.bot) {
        final type = chat.obj('type');
        final supergroupId = type?.int64('supergroup_id');
        if (supergroupId != null && supergroupId > 0) {
          try {
            final full = await query({
              '@type': 'getSupergroupFullInfo',
              'supergroup_id': supergroupId,
            }).timeout(const Duration(seconds: 6));
            memberCount =
                full.integer('member_count') ??
                full.integer('subscriber_count') ??
                memberCount;
            onlineCount = full.integer('online_count') ?? 0;
          } catch (_) {
            // full info 失败不阻塞，用 chat 基础成员数。
          }
        }
      }

      int? lastActiveAt;
      try {
        final history = await query({
          '@type': 'getChatHistory',
          'chat_id': chatId,
          'from_message_id': 0,
          'offset': 0,
          'limit': 1,
          'only_local': false,
        }).timeout(const Duration(seconds: 8));
        final messages = history['messages'];
        if (messages is List && messages.isNotEmpty && messages.first is Map) {
          final date = (messages.first as Map)['date'];
          if (date is int) lastActiveAt = date;
        }
      } catch (_) {}

      return {
        'entry_id': e.dbId,
        'reachable': true,
        'member_count': memberCount,
        'online_count': onlineCount,
        if (lastActiveAt != null)
          'last_active_at': DateTime.fromMillisecondsSinceEpoch(
            lastActiveAt * 1000,
          ).toUtc().toIso8601String(),
      };
    } catch (err) {
      if (!_isCurrentAccount(generation)) return null;
      if (err is TdError && err.code == 429) {
        _verifyRateLimited = true;
      }
      // 仅 TDLib 明确“聊天不存在”（400 + not found）视为确认死亡；
      // 超时/无权限/网络抖动等临时失败跳过上报，避免误隐藏。
      final notFound =
          err is TdError &&
          err.code == 400 &&
          (err.message.toLowerCase().contains('not found'));
      if (notFound) {
        return {'entry_id': e.dbId, 'dead': true};
      }
      return null;
    }
  }

  Future<bool>? _deviceInFlight;

  /// Device identity is required by paid/quota-bound operations even when the
  /// resource plaza has never loaded. Share registration across concurrent
  /// callers, and leave failed attempts retryable.
  Future<bool> ensureDevice() {
    if (ResourceApi.hasDevice) return Future<bool>.value(true);
    final pending = _deviceInFlight;
    if (pending != null) return pending;
    late final Future<bool> inFlight;
    inFlight = _restoreOrRegisterDevice().whenComplete(() {
      if (identical(_deviceInFlight, inFlight)) _deviceInFlight = null;
    });
    _deviceInFlight = inFlight;
    return inFlight;
  }

  /// 注册服务端设备身份（一次性，device 级存储）；失败不阻塞离线使用。
  Future<bool> _restoreOrRegisterDevice() async {
    _prefs ??= await SharedPreferences.getInstance();
    final prefs = _prefs!;
    final storedId = prefs.getString(_deviceIdKey);
    final storedSecret = prefs.getString(_deviceSecretKey);
    if (storedId != null &&
        storedId.isNotEmpty &&
        storedSecret != null &&
        storedSecret.isNotEmpty) {
      ResourceApi.configureDevice(
        deviceId: storedId,
        deviceSecret: storedSecret,
      );
      return ResourceApi.hasDevice;
    }
    if (!ResourceApi.isConfigured) return false;
    var install = prefs.getString(_deviceInstallKey);
    if (install == null || install.isEmpty) {
      install = _randomId();
      await prefs.setString(_deviceInstallKey, install);
    }
    final registered = await ResourceApi.registerDevice(
      fingerprint: 'navo-$install',
      platform: defaultTargetPlatform.name,
      appVersion: '1.0',
    );
    if (registered == null ||
        registered.deviceId.trim().isEmpty ||
        registered.deviceSecret.trim().isEmpty) {
      return false;
    }
    ResourceApi.configureDevice(
      deviceId: registered.deviceId,
      deviceSecret: registered.deviceSecret,
    );
    await prefs.setString(_deviceIdKey, registered.deviceId);
    await prefs.setString(_deviceSecretKey, registered.deviceSecret);
    return ResourceApi.hasDevice;
  }

  /// 旧版按设备存储的数据一次性迁移到当前登录账号的分桶。
  void _migrateLegacyKeys(SharedPreferences prefs) {
    for (final entry in _legacyKeys.entries) {
      final nsKey = _ns(entry.value);
      if (prefs.containsKey(nsKey) || !prefs.containsKey(entry.key)) continue;
      final value = prefs.get(entry.key);
      prefs.remove(entry.key);
      if (value == null) continue;
      prefs.setString(nsKey, value as String);
    }
  }

  /// 切换到指定登录账号时重载全部资源数据（浏览/申请/绑定身份）。
  Future<void> reloadForAccount(int slot) async {
    _prefs ??= await SharedPreferences.getInstance();
    // A page or delayed reload from a previous account must not restore it.
    if (slot != _activeSlot()) return;
    if (slot == _accountSlot) {
      if (_loaded) return;
      if (_loadInFlightSlot == slot && _loadInFlight != null) {
        await _loadInFlight;
        return;
      }
    }
    _activateAccount(slot);
    await ensureLoaded();
  }

  void _activateAccount(int slot) {
    if (_disposed || slot != _activeSlot() || slot == _accountSlot) return;
    _accountGeneration++;
    _automaticBinding.cancel();
    _accountSlot = slot;
    _bindingLoaded = false;
    _submissionsLoaded = false;
    _loadInFlight = null;
    _loadInFlightSlot = null;
    _loaded = false;
    _views.clear();
    _joins.clear();
    _recentOrder.clear();
    _submissions.clear();
    _verifiedAt.clear();
    _verifyRateLimited = false;
    _categories = const [];
    ++_catalogGeneration;
    _knownEntries.clear();
    _promoted = const [];
    _catalogCategory = null;
    _catalogQuery = '';
    _catalogRecommendedOnly = true;
    _catalogHasMore = false;
    _code = null;
    _url = null;
    _boundTgUserId = null;
    _boundUsername = null;
    ResourceApi.currentTgUserId = null;
    _clientId = null;
    _catalog = const [];
    _catalogLoading = false;
    _catalogFailed = false;
    if (_prefs != null) {
      _migrateLegacyKeys(_prefs!);
      _loadBinding(_prefs!);
      _bindingLoaded = true;
    }
    ResourceApi.currentTgUserId = boundTgUserId;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _accountGeneration++;
    _automaticBinding.cancel();
    unawaited(_accountChanges?.cancel());
    super.dispose();
  }

  void _loadBinding(SharedPreferences prefs) {
    final code = prefs.getString(_bindingCodeKey);
    if (code != null && code.isNotEmpty) {
      _code = code;
      _url = prefs.getString(_bindingUrlKey);
    }
    final raw = prefs.getString(_sessionKey);
    if (raw == null || raw.isEmpty) return;
    try {
      final s = jsonDecode(raw);
      if (s is Map) {
        // Legacy UI cache needs identity metadata only, never bearer tokens.
        if (s.remove('accessToken') != null || s.containsKey('refreshToken')) {
          s.remove('refreshToken');
          unawaited(prefs.setString(_sessionKey, jsonEncode(s)));
        }
        _boundTgUserId = s['tgUserId'] is num
            ? (s['tgUserId'] as num).toInt().toString()
            : (s['tgUserId'] as String?)?.trim();
        _boundUsername = (s['username'] as String?) ?? '';
      }
    } catch (_) {}
    // 缓存里当前账号与绑定身份不一致时，不展示该绑定（交给异步校验归位/清除）。
    final bound = int.tryParse(_boundTgUserId ?? '');
    if (bound != null) {
      final seed = MeProfileCache.load(prefs, _slot);
      if (seed != null && seed.userId > 0 && seed.userId != bound) {
        _boundTgUserId = null;
        _boundUsername = null;
        _code = null;
        _url = null;
      }
    }
  }

  Future<int?> _currentAccountTgId() async {
    if (_readUserId != null) return _readUserId();
    final slot = _slot;
    final clientId = TdClient.shared.clientId(slot) ?? 0;
    if (!TdClient.shared.isClientActiveForSlot(slot, clientId)) return null;
    try {
      final me = await TdClient.shared
          .queryTo({'@type': 'getMe'}, clientId)
          .timeout(const Duration(seconds: 5));
      if (slot != _slot ||
          !TdClient.shared.isClientActiveForSlot(slot, clientId)) {
        return null;
      }
      final id = me.int64('id');
      return id;
    } catch (_) {
      return null;
    }
  }

  /// 绑定身份必须等于当前登录账号；不一致时自动归位到正确账号，找不到则清除。
  Future<void> _validateBindingWithMe() async {
    final generation = _accountGeneration;
    final expectedSlot = _slot;
    final prefs = _prefs;
    if (prefs == null) return;
    final raw = prefs.getString(_sessionKey);
    if (raw == null || raw.isEmpty) return;
    int? bound;
    try {
      final s = jsonDecode(raw);
      if (s is Map) {
        final v = s['tgUserId'];
        bound = v is num ? v.toInt() : int.tryParse('$v');
      }
    } catch (_) {}
    if (bound == null) return;
    final meId = await _currentAccountTgId();
    if (!_isCurrentAccount(generation) || expectedSlot != _slot) return;
    if (meId == null || meId == bound) return;
    var moved = false;
    for (final slot in TdClient.shared.configuredSlots) {
      if (slot == _slot) continue;
      final seed = MeProfileCache.load(prefs, slot);
      if (seed != null && seed.userId == bound) {
        _relocateToSlot(prefs, slot);
        moved = true;
        break;
      }
    }
    if (!moved) {
      for (final entry in _legacyKeys.entries) {
        if (!_isCurrentAccount(generation)) return;
        await prefs.remove(_ns(entry.value));
      }
    }
    if (!_isCurrentAccount(generation)) return;
    // 重置内存并重载（当前账号显示未绑定）。
    _loaded = false;
    _views.clear();
    _joins.clear();
    _submissions.clear();
    _code = null;
    _url = null;
    _boundTgUserId = null;
    _boundUsername = null;
    await ensureLoaded();
    notifyListeners();
  }

  /// 同步服务端绑定标记，但只承认本机安全存储中的真实会话。
  /// 会话不可跨设备复制；新设备必须重新完成一次 Bot 验证。服务端明确
  /// 未绑定时清除本地状态，拉取失败（离线）则保留现状。
  Future<void> _syncBindingFromServer() async {
    final generation = _accountGeneration;
    final expectedSlot = _slot;
    final sessionKey = _sessionKey;
    final codeKey = _bindingCodeKey;
    final urlKey = _bindingUrlKey;
    if (!ResourceApi.isConfigured) return;
    final meId = await _currentAccountTgId();
    if (meId == null || !_isCurrentAccount(generation)) return;
    final clientId = await _ensureClientId();
    if (!_isCurrentAccount(generation)) return;
    final res = await ResourceApi.fetchOwnerBinding(
      tgUserId: meId,
      clientId: clientId,
    );
    if (res == null ||
        !_isCurrentAccount(generation) ||
        expectedSlot != _slot) {
      return;
    }
    if (res.bound) {
      // A server-side marker is not a portable credential. Secure-storage
      // sessions stay device-local, so another device must verify again.
      final token = await OwnerSessionStore.token(meId);
      if (!_isCurrentAccount(generation) || expectedSlot != _slot) return;
      if (token == null) {
        _boundTgUserId = null;
        _boundUsername = null;
        ResourceApi.currentTgUserId = null;
        await _prefs?.remove(sessionKey);
        if (!_isCurrentAccount(generation)) return;
        notifyListeners();
        return;
      }
      if (_boundTgUserId == null) {
        _boundTgUserId = '$meId';
        _boundUsername = res.username.isEmpty ? res.displayName : res.username;
        ResourceApi.currentTgUserId = meId;
        await _prefs?.setString(
          sessionKey,
          jsonEncode({'tgUserId': meId, 'username': _boundUsername}),
        );
        notifyListeners();
        unawaited(syncRemoteSubmissions());
      }
      return;
    }
    if (_boundTgUserId != null) {
      _boundTgUserId = null;
      _boundUsername = null;
      _code = null;
      _url = null;
      ResourceApi.currentTgUserId = null;
      notifyListeners();
      await _prefs?.remove(sessionKey);
      await _prefs?.remove(codeKey);
      await _prefs?.remove(urlKey);
    }
  }

  /// 把当前账号槽位的资源数据整体搬到目标槽位（绑定身份归属的账号）。
  void _relocateToSlot(SharedPreferences prefs, int targetSlot) {
    for (final entry in _legacyKeys.entries) {
      final base = entry.value;
      final fromKey = _ns(base);
      final toKey = 'navo.resource.$targetSlot.$base';
      if (prefs.containsKey(toKey)) continue;
      final value = prefs.get(fromKey);
      if (value == null) continue;
      prefs.setString(toKey, value as String);
      prefs.remove(fromKey);
    }
  }

  Map<String, int> _readIntMap(SharedPreferences prefs, String key) {
    final raw = prefs.getString(key);
    final out = <String, int>{};
    if (raw == null || raw.isEmpty) return out;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        for (final e in decoded.entries) {
          final v = e.value;
          if (v is num) out['${e.key}'] = v.toInt();
        }
      }
    } catch (_) {}
    return out;
  }

  List<ResourceEntry> get catalog => _catalog;

  bool get catalogHasMore => _catalogHasMore;
  String? get catalogCategory => _catalogCategory;
  String get catalogQuery => _catalogQuery;

  /// 当前有效推广中的条目：按开始时间降序（最近开通在前）。
  List<ResourceEntry> get promotedEntries {
    final list = _promoted.toList();
    list.sort((a, b) {
      final at =
          (b.promotionStartedAt ??
                  b.promotionUntil ??
                  DateTime.fromMillisecondsSinceEpoch(0))
              .compareTo(
                a.promotionStartedAt ??
                    a.promotionUntil ??
                    DateTime.fromMillisecondsSinceEpoch(0),
              );
      if (at != 0) return at;
      return a.title.compareTo(b.title);
    });
    return list;
  }

  /// 首次加载（含目录在线拉取）是否已完成。
  bool get loaded => _loaded;

  /// 目录是否正在从服务端拉取（首次打开时界面显示加载态）。
  bool get catalogLoading => _catalogLoading;

  /// 服务端目录拉取失败（保留空目录，界面提示重试，不回落本地数据）。
  bool get catalogFailed => _catalogFailed;

  /// 目录在线加载失败后的重试：重置加载态并重新走 ensureLoaded。
  Future<void> retryCatalog() async {
    if (_catalog.isNotEmpty && _catalogHasMore) {
      await loadMoreCatalog();
      return;
    }
    _catalogFailed = false;
    _catalogLoading = true;
    final generation = ++_catalogGeneration;
    final slot = _slot;
    notifyListeners();
    final remote = await ResourceApi.fetchCatalogPage(
      offset: 0,
      category: _catalogCategory,
      query: _catalogQuery,
      recommendedOnly: _catalogRecommendedOnly,
    );
    if (generation != _catalogGeneration || slot != _slot) return;
    _catalogLoading = false;
    _catalogFailed = remote == null;
    if (remote != null) {
      _catalog = remote.entries;
      _knownEntries.addEntries(remote.entries.map((e) => MapEntry(e.id, e)));
      _catalogHasMore = remote.hasMore;
      if (remote.categories.isNotEmpty) _categories = remote.categories;
      if (remote.promoted.isNotEmpty) _promoted = remote.promoted;
    }
    notifyListeners();
  }

  /// 二级分类：优先服务端在线分类，未配置/离线时用内置分类兜底。
  List<ResourceCategory> get categories {
    final source = _categories.isNotEmpty
        ? _categories
        : [
            for (final slug in ResourceCategories.all)
              ResourceCategory(slug: slug),
          ];
    // 群组/机器人是一级分类，过滤掉（双保险，兼容旧数据）。
    return [
      for (final c in source)
        if (c.slug != 'community' && c.slug != 'bots') c,
    ];
  }

  List<String> get secondaryCategorySlugs => [
    for (final c in categories) c.slug,
  ];

  List<ResourceEntry> entriesFor({
    String? category,
    String query = '',
    String language = 'all',
    bool recommendedFirst = false,
    bool recommendedOnly = false,
  }) {
    return filterCatalog(
      _catalog,
      category: category,
      query: query,
      language: language,
      recommendedFirst: recommendedFirst,
      recommendedOnly: recommendedOnly,
    );
  }

  /// 纯过滤 + 排序（可单测），[entriesFor] 与测试共享同一逻辑。
  static List<ResourceEntry> filterCatalog(
    List<ResourceEntry> source, {
    String? category,
    String query = '',
    String language = 'all',
    bool recommendedFirst = false,
    bool recommendedOnly = false,
  }) {
    final q = query.trim().toLowerCase();
    final list = [
      for (final e in source)
        if ((!recommendedOnly || e.recommended) &&
            (category == null || e.category == category) &&
            _matchesLanguage(e, language) &&
            (q.isEmpty ||
                e.title.toLowerCase().contains(q) ||
                e.username.toLowerCase().contains(q) ||
                e.description.toLowerCase().contains(q) ||
                e.tags.any((t) => t.toLowerCase().contains(q))))
          e,
    ];
    _applySort(list, q, recommendedFirst: recommendedFirst);
    return list;
  }

  /// Looks up a catalog entry by slug (used by navo://open deep links).
  ResourceEntry? entryBySlug(String slug) {
    final target = slug.trim().toLowerCase();
    if (target.isEmpty) return null;
    return _knownEntries[target] ??
        _catalog.where((e) => e.id.toLowerCase() == target).firstOrNull;
  }

  Future<ResourceEntry?> resolveEntryBySlug(String slug) async {
    final cached = entryBySlug(slug);
    if (cached != null) return cached;
    final slot = _slot;
    final found = await ResourceApi.fetchCatalogEntriesBySlugs([slug]);
    if (slot != _slot || found == null || found.isEmpty) return null;
    _knownEntries[found.first.id] = found.first;
    return found.first;
  }

  static bool _matchesLanguage(ResourceEntry e, String language) {
    if (language == 'all') return true;
    final code = resourceLanguageCode(e.language);
    if (language == 'other') {
      return code != 'zh' && code != 'en' && code != 'all';
    }
    return code == language;
  }

  /// 排序：有搜索词先按相关性；否则按得分降序、同名按标题。
  /// [recommendedFirst] 为 true 时（分类视图），推荐条目排在前面。
  static void _applySort(
    List<ResourceEntry> list,
    String q, {
    bool recommendedFirst = false,
  }) {
    int relevance(ResourceEntry e) {
      if (q.isEmpty) return 0;
      final t = e.title.toLowerCase();
      final u = e.username.toLowerCase();
      final d = e.description.toLowerCase();
      if (t == q) return 5;
      if (t.startsWith(q)) return 4;
      if (t.contains(q) || u.contains(q)) return 3;
      if (d.contains(q)) return 2;
      if (e.tags.any((tag) => tag.toLowerCase().contains(q))) return 1;
      return 0;
    }

    list.sort((a, b) {
      final rel = relevance(b).compareTo(relevance(a));
      if (rel != 0) return rel;
      if (recommendedFirst) {
        // compare(a,b) < 0 → a 在前；推荐（0）< 普通（1）→ 推荐置顶。
        final rec = (a.recommended ? 0 : 1).compareTo(b.recommended ? 0 : 1);
        if (rec != 0) return rec;
      }
      final score = b.promoScore.compareTo(a.promoScore);
      return score != 0 ? score : a.title.compareTo(b.title);
    });
  }

  List<ResourceEntry> get recentEntries {
    if (_recentOrder.isNotEmpty) {
      return [
        for (final id in _recentOrder)
          if (_knownEntries[id] != null) _knownEntries[id]!,
      ];
    }
    final ids = _views.keys.toList()
      ..sort((a, b) => (_views[b] ?? 0).compareTo(_views[a] ?? 0));
    return [
      for (final id in ids)
        if (_knownEntries[id] != null) _knownEntries[id]!,
    ];
  }

  void recordView(String id) {
    _views[id] = (_views[id] ?? 0) + 1;
    _persistMap(_viewsKey, _views);
    final dbId = _dbIdFor(id);
    if (dbId != null) {
      unawaited(_recordViewRemote(id, dbId));
    }
    notifyListeners();
  }

  Future<void> _recordViewRemote(String id, int dbId) async {
    if (!ResourceApi.isConfigured) return;
    final generation = _accountGeneration;
    final ownerTg = boundTgUserId;
    final clientId = await _ensureClientId();
    if (!_isCurrentAccount(generation)) return;
    unawaited(ResourceApi.reportEvent(entryDbId: dbId, clientId: clientId));
    final recorded = await ResourceApi.recordRecentView(
      entryDbId: dbId,
      clientId: clientId,
      ownerTg: ownerTg,
    );
    if (!recorded || !_isCurrentAccount(generation)) return;
    _recentOrder
      ..remove(id)
      ..insert(0, id);
    if (_recentOrder.length > 50) {
      _recentOrder.removeRange(50, _recentOrder.length);
    }
    notifyListeners();
    await _prefs?.setString(_recentOrderKey, jsonEncode(_recentOrder));
  }

  void recordJoin(String id) {
    _joins[id] = (_joins[id] ?? 0) + 1;
    _persistMap(_joinsKey, _joins);
    final dbId = _dbIdFor(id);
    if (dbId != null) {
      final generation = _accountGeneration;
      unawaited(() async {
        final clientId = await _ensureClientId();
        if (!_isCurrentAccount(generation)) return;
        await ResourceApi.reportEvent(
          entryDbId: dbId,
          eventType: 'join',
          clientId: clientId,
        );
      }());
    }
    notifyListeners();
  }

  int? _dbIdFor(String id) {
    return _knownEntries[id]?.dbId;
  }

  List<ResourceSubmission> get submissions => List.unmodifiable(_submissions);

  ResourceSubmission? submissionForChat(int chatId) {
    for (final s in _submissions) {
      if (s.chatId == chatId) return s;
    }
    return null;
  }

  /// 是否已真正上架（已通过/已收录），用于资料页隐藏推广入口。
  /// 仅“待审核”不隐藏：允许重新提交更新申请（后端同群去重，不产生重复），
  /// 也避免本地残留的 pending 记录把推广按钮永久藏起来。
  bool hasActiveSubmission(int chatId) {
    final s = submissionForChat(chatId);
    if (s == null) return false;
    return s.status == 'approved' || s.status == 'listed';
  }

  /// True when the current device has bound a real Telegram owner identity.
  bool get isOwnerBound => _boundTgUserId != null && _boundTgUserId!.isNotEmpty;

  String? get boundUsername => _boundUsername;

  int? get boundTgUserId {
    final v = _boundTgUserId;
    return v == null ? null : int.tryParse(v);
  }

  String? get pendingBindingCode => _code;

  String? get pendingBindingUrl => _url;

  Future<bool> startOwnerBinding({bool Function()? isCurrent}) async {
    final slot = TdClient.shared.activeSlot;
    final tdClient = TdClient.shared.requestClientId;
    await ensureIdentityLoaded();
    if (!ResourceApi.isConfigured) return false;
    final generation = _accountGeneration;
    bool current() =>
        _isCurrentAccount(generation) &&
        slot == _slot &&
        TdClient.shared.isClientActiveForSlot(slot, tdClient) &&
        (isCurrent?.call() ?? true);
    if (!current()) return false;
    final clientId = await _ensureClientId();
    if (!current()) return false;
    final res = await ResourceApi.startOwnerBinding(clientId: clientId);
    if (!current() || res == null || res.code.isEmpty) return false;
    final codeKey = _bindingCodeKey;
    final urlKey = _bindingUrlKey;
    _code = res.code;
    _url = res.url;
    await _prefs?.setString(codeKey, res.code);
    await _prefs?.setString(urlKey, res.url);
    if (!current()) return false;
    notifyListeners();
    return true;
  }

  Future<bool> bindOwnerAutomatically({int? expectedTgUserId}) async {
    final slot = TdClient.shared.activeSlot;
    final tdClient = TdClient.shared.requestClientId;
    await ensureIdentityLoaded();
    final generation = _accountGeneration;
    bool current() =>
        _isCurrentAccount(generation) &&
        _slot == slot &&
        TdClient.shared.isClientActiveForSlot(slot, tdClient);
    return _automaticBinding.ensure(
      key: (slot, tdClient),
      isCurrent: current,
      expectedUserId: expectedTgUserId,
      query: (body) => TdClient.shared.queryTo(
        body,
        tdClient,
        timeout: const Duration(seconds: 10),
      ),
      readToken: OwnerSessionStore.token,
      begin: (fresh, valid) async {
        await ensureIdentityLoaded();
        if (!current() || !valid()) return null;
        if (fresh || (_code ?? '').isEmpty || (_url ?? '').isEmpty) {
          if (!await startOwnerBinding(isCurrent: () => current() && valid())) {
            return null;
          }
        }
        return (code: _code!, url: _url!);
      },
      poll: (code) async {
        final clientId = await _ensureClientId();
        if (!current()) return null;
        return ResourceApi.checkOwnerBinding(code: code, clientId: clientId);
      },
      save: (result, valid) async {
        if (!current() || !valid()) return false;
        final codeKey = _bindingCodeKey;
        final urlKey = _bindingUrlKey;
        final saved = await _saveSession(
          token: result.token!,
          refreshToken: result.refreshToken!,
          expiresAt: result.expiresAt!,
          tgUserId: result.tgUserId!,
          username: result.username ?? '',
          isCurrent: valid,
        );
        if (!saved || !current() || !valid()) return false;
        _code = null;
        _url = null;
        await _prefs?.remove(codeKey);
        await _prefs?.remove(urlKey);
        return current() && valid();
      },
    );
  }

  Future<OwnerBindingStatus> pollOwnerBinding() async {
    final expectedSlot = TdClient.shared.activeSlot;
    final expectedTdClient = TdClient.shared.requestClientId;
    await ensureIdentityLoaded();
    if (expectedSlot != _slot ||
        !TdClient.shared.isClientActiveForSlot(
          expectedSlot,
          expectedTdClient,
        )) {
      return OwnerBindingStatus.failed;
    }
    final codeKey = _bindingCodeKey;
    final urlKey = _bindingUrlKey;
    final code = _code;
    final generation = _accountGeneration;
    bool current() =>
        _isCurrentAccount(generation) &&
        expectedSlot == _slot &&
        TdClient.shared.isClientActiveForSlot(expectedSlot, expectedTdClient) &&
        code == _code;
    if (code == null || code.isEmpty) return OwnerBindingStatus.failed;
    final clientId = await _ensureClientId();
    final res = await ResourceApi.checkOwnerBinding(
      code: code,
      clientId: clientId,
    );
    if (!current()) return OwnerBindingStatus.failed;
    if (res == null) return OwnerBindingStatus.pending;
    switch (res.status) {
      case 'confirmed':
        final tg = res.tgUserId;
        if (tg == null) return OwnerBindingStatus.pending;
        // 绑定身份必须与当前登录账号一致，防止用错 Telegram 账号确认。
        int? meId;
        try {
          meId = (await TdClient.shared.queryTo({
            '@type': 'getMe',
          }, expectedTdClient)).int64('id');
        } catch (_) {}
        if (!current()) return OwnerBindingStatus.failed;
        if (meId == null || meId != tg) {
          _code = null;
          _url = null;
          await _prefs?.remove(codeKey);
          await _prefs?.remove(urlKey);
          notifyListeners();
          return OwnerBindingStatus.mismatch;
        }
        if ((res.token ?? '').isEmpty ||
            (res.refreshToken ?? '').isEmpty ||
            (res.expiresAt ?? 0) <=
                DateTime.now().millisecondsSinceEpoch ~/ 1000) {
          return OwnerBindingStatus.failed;
        }
        final saved = await _saveSession(
          token: res.token ?? '',
          refreshToken: res.refreshToken ?? '',
          expiresAt: res.expiresAt ?? 0,
          tgUserId: tg,
          username: res.username ?? '',
          isCurrent: current,
        );
        if (!saved || !current()) return OwnerBindingStatus.failed;
        _code = null;
        _url = null;
        await _prefs?.remove(codeKey);
        await _prefs?.remove(urlKey);
        // 绑定完成后立即拉取账号数据（跨设备）并同步收藏/最近。
        unawaited(syncActivity());
        unawaited(syncRemoteSubmissions());
        return OwnerBindingStatus.confirmed;
      case 'expired':
      case 'unknown':
        _code = null;
        _url = null;
        await _prefs?.remove(codeKey);
        await _prefs?.remove(urlKey);
        return OwnerBindingStatus.expired;
      default:
        return OwnerBindingStatus.pending;
    }
  }

  Future<bool> _saveSession({
    required String token,
    required String refreshToken,
    required int expiresAt,
    required int tgUserId,
    required String username,
    bool Function()? isCurrent,
  }) async {
    final generation = _accountGeneration;
    final expectedSlot = _slot;
    final sessionKey = _sessionKey;
    if (!(isCurrent?.call() ?? true)) return false;
    await OwnerSessionStore.save(tgUserId, token, refreshToken, expiresAt);
    if (!_isCurrentAccount(generation) ||
        expectedSlot != _slot ||
        !(isCurrent?.call() ?? true)) {
      return false;
    }
    _boundTgUserId = '$tgUserId';
    _boundUsername = username;
    ResourceApi.currentTgUserId = tgUserId;
    notifyListeners();
    await _prefs?.setString(
      sessionKey,
      jsonEncode({
        'tgUserId': tgUserId,
        'username': username,
        'expiresAt': expiresAt,
      }),
    );
    return _isCurrentAccount(generation) &&
        expectedSlot == _slot &&
        (isCurrent?.call() ?? true);
  }

  Future<void> unbindOwner() async {
    await ensureIdentityLoaded();
    final generation = _accountGeneration;
    final expectedSlot = _slot;
    final sessionKey = _sessionKey;
    final codeKey = _bindingCodeKey;
    final urlKey = _bindingUrlKey;
    final tg = boundTgUserId;
    if (tg != null && ResourceApi.isConfigured) {
      final clientId = await _ensureClientId();
      final token = await OwnerSessionStore.token(tg);
      if (!_isCurrentAccount(generation) || expectedSlot != _slot) return;
      if (token == null ||
          !await ResourceApi.unbindOwner(
            tgUserId: tg,
            token: token,
            clientId: clientId,
          )) {
        throw StateError('identity_required');
      }
      await OwnerSessionStore.remove(tg);
    }
    if (!_isCurrentAccount(generation) || expectedSlot != _slot) return;
    _boundTgUserId = null;
    _boundUsername = null;
    _code = null;
    _url = null;
    ResourceApi.currentTgUserId = null;
    notifyListeners();
    await _prefs?.remove(sessionKey);
    await _prefs?.remove(codeKey);
    await _prefs?.remove(urlKey);
  }

  /// 服务端为唯一数据源：合并状态/备注/条目，并移除服务端已不存在的本地申请
  /// （拉取失败时保留本地，离线可用）。
  Future<void> syncRemoteSubmissions() async {
    final generation = _accountGeneration;
    await ensureIdentityLoaded();
    if (!_isCurrentAccount(generation)) return;
    _loadSubmissions(_prefs!);
    notifyListeners();
    if (!ResourceApi.isConfigured || !_isCurrentAccount(generation)) return;
    await ensureDevice();
    if (!_isCurrentAccount(generation)) return;
    final clientId = await _ensureClientId();
    if (!_isCurrentAccount(generation)) return;
    final remote = await ResourceApi.fetchMySubmissions(
      clientId: clientId,
      ownerTg: boundTgUserId,
    );
    if (remote == null || !_isCurrentAccount(generation)) return;

    final byChat = <int, Map<String, dynamic>>{};
    for (final m in remote) {
      final chatId = m['chat_id'];
      if (chatId is num) byChat[chatId.toInt()] = m;
    }
    final remoteChats = byChat.keys.toSet();
    var changed = false;
    for (var i = 0; i < _submissions.length; i++) {
      final s = _submissions[i];
      final r = byChat[s.chatId];
      if (r == null) continue;
      _submissions[i] = ResourceSubmission(
        chatId: s.chatId,
        title: (r['title'] as String?) ?? s.title,
        username: (r['username'] as String?) ?? s.username,
        category: (r['category'] as String?) ?? s.category,
        description: (r['description'] as String?) ?? s.description,
        createdAt: s.createdAt,
        status: (r['status'] as String?) ?? s.status,
        reviewNote: (r['review_note'] as String?) ?? s.reviewNote,
        entryId: (r['entry_id'] as num?)?.toInt() ?? s.entryId,
        kind: (r['kind'] as String?) ?? s.kind,
        inviteLink: (r['invite_link'] as String?) ?? s.inviteLink,
        metrics: r['metrics'] is Map
            ? Map<String, dynamic>.from(r['metrics'] as Map)
            : s.metrics,
      );
      byChat.remove(s.chatId);
      changed = true;
    }
    for (final r in byChat.values) {
      final chatId = (r['chat_id'] as num?)?.toInt() ?? 0;
      if (chatId == 0) continue;
      final createdAt = _parseIsoSeconds(r['created_at']) ?? 0;
      _submissions.insert(
        0,
        ResourceSubmission(
          chatId: chatId,
          title: (r['title'] as String?) ?? '',
          username: (r['username'] as String?) ?? '',
          category: (r['category'] as String?) ?? ResourceCategories.community,
          description: (r['description'] as String?) ?? '',
          createdAt: createdAt,
          status: (r['status'] as String?) ?? 'pending',
          reviewNote: r['review_note'] as String?,
          entryId: (r['entry_id'] as num?)?.toInt(),
          kind: (r['kind'] as String?) ?? _inferKind(r['username']),
          inviteLink: (r['invite_link'] as String?)?.trim(),
          metrics: r['metrics'] is Map
              ? Map<String, dynamic>.from(r['metrics'] as Map)
              : null,
        ),
      );
      changed = true;
    }
    // 服务端为准：服务端已没有的本地申请（未成功提交/已被删除）移除。
    final beforeRemove = _submissions.length;
    _submissions.removeWhere(
      (s) => s.chatId != 0 && !remoteChats.contains(s.chatId),
    );
    changed = changed || _submissions.length != beforeRemove;
    final before = _submissions.length;
    _dedupeSubmissions();
    changed = changed || _submissions.length != before;
    if (changed) {
      final key = _subsKey;
      final value = jsonEncode([for (final s in _submissions) s.toJson()]);
      notifyListeners();
      await _prefs?.setString(key, value);
    }
  }

  /// 同一聊天只保留一条申请（本地重复提交、历史脏数据去重）。
  void _dedupeSubmissions() {
    final seen = <int>{};
    final out = <ResourceSubmission>[];
    for (final s in _submissions) {
      if (s.chatId == 0) {
        out.add(s);
        continue;
      }
      if (!seen.add(s.chatId)) continue;
      out.add(s);
    }
    if (out.length != _submissions.length) {
      _submissions
        ..clear()
        ..addAll(out);
    }
  }

  String? _inferKind(Object? username) {
    final u = '$username'.toLowerCase();
    if (u.isEmpty) return null;
    return u.contains('bot') ? 'bot' : 'group';
  }

  /// 拉取服务端收藏与最近查看（服务端为准，本地仅缓存）。
  Future<void> syncActivity() async {
    final generation = _accountGeneration;
    await ensureLoaded();
    if (!ResourceApi.isConfigured || !_isCurrentAccount(generation)) return;
    final clientId = await _ensureClientId();
    if (!_isCurrentAccount(generation)) return;
    final data = await ResourceApi.fetchMyActivity(
      clientId: clientId,
      ownerTg: boundTgUserId,
    );
    if (data == null || !_isCurrentAccount(generation)) return;
    _recentOrder
      ..clear()
      ..addAll(data);
    final key = _recentOrderKey;
    final value = jsonEncode(_recentOrder);
    notifyListeners();
    await _prefs?.setString(key, value);
  }

  int? _parseIsoSeconds(Object? value) {
    if (value is num) return value.toInt();
    if (value is String) {
      final parsed = DateTime.tryParse(value);
      if (parsed != null) return parsed.millisecondsSinceEpoch ~/ 1000;
    }
    return null;
  }

  void _persistMap(String key, Map<String, int> map) {
    _prefs?.setString(key, jsonEncode(map));
  }
}
