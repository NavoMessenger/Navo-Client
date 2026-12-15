import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'plus_identity_service.dart';
import 'plus_platform.dart';
import 'plus_store_environment.dart';

enum PlusStatus { unknown, free, active, revoked, unavailable }

bool shouldAllowNavoAds({
  required PlusStatus status,
  required bool verifiedActive,
}) => status != PlusStatus.unknown && !verifiedActive;

class PlusAccountGrant {
  const PlusAccountGrant({
    required this.telegramId,
    required this.owner,
    required this.environment,
    required this.active,
    required this.lifetime,
    required this.status,
    this.expiresAt,
    this.subscriptionStore,
    this.subscriptionProduct,
  });

  final String telegramId;
  final String owner;
  final String environment;
  final bool active;
  final bool lifetime;
  final DateTime? expiresAt;
  final String? subscriptionStore;
  final String? subscriptionProduct;
  final PlusStatus status;

  bool activeAt([DateTime? now]) => plusGrantActive(
    verified: active,
    lifetime: lifetime,
    expiresAt: expiresAt,
    now: now,
  );

  bool permitsDiscoverySync(String account, [DateTime? now]) =>
      telegramId == account && environment == 'production' && activeAt(now);

  static PlusAccountGrant fromResult({
    required String telegramId,
    required String owner,
    required Map<dynamic, dynamic> result,
  }) {
    final verified = result['active'] == true;
    final lifetime =
        result['lifetime'] == true ||
        (result['lifetime'] == null && result['expiresAt'] == null && verified);
    final expiresAt = DateTime.tryParse(result['expiresAt']?.toString() ?? '');
    final isActive = plusGrantActive(
      verified: verified,
      lifetime: lifetime,
      expiresAt: expiresAt,
    );
    return PlusAccountGrant(
      telegramId: telegramId,
      owner: owner,
      environment: result['environment'] as String,
      active: verified,
      lifetime: lifetime,
      expiresAt: expiresAt,
      subscriptionStore: result['subscriptionStore'] as String?,
      subscriptionProduct: result['subscriptionProduct'] as String?,
      status: result['stale'] == true && !isActive
          ? PlusStatus.unavailable
          : isActive
          ? PlusStatus.active
          : result['revoked'] == true
          ? PlusStatus.revoked
          : PlusStatus.free,
    );
  }

  Map<String, dynamic> toJson() => {
    'environment': environment,
    'active': active,
    'lifetime': lifetime,
    'expiresAt': expiresAt?.toUtc().toIso8601String(),
    'subscriptionStore': subscriptionStore,
    'subscriptionProduct': subscriptionProduct,
  };
}

PlusAccountGrant? selectDevicePlusGrant(
  Iterable<PlusAccountGrant> grants, {
  DateTime? now,
}) {
  final active = grants.where((grant) => grant.activeAt(now)).toList()
    ..sort((a, b) {
      if (a.lifetime != b.lifetime) return a.lifetime ? -1 : 1;
      final expiry = (b.expiresAt ?? DateTime.fromMillisecondsSinceEpoch(0))
          .compareTo(a.expiresAt ?? DateTime.fromMillisecondsSinceEpoch(0));
      return expiry != 0 ? expiry : a.telegramId.compareTo(b.telegramId);
    });
  return active.firstOrNull;
}

class PlusEntitlementStore extends ChangeNotifier {
  static final shared = PlusEntitlementStore();
  static const defaultEnvironment = String.fromEnvironment(
    'NAVO_PLUS_ENVIRONMENT',
    defaultValue: 'production',
  );
  static const _storage = FlutterSecureStorage();

  final Map<String, PlusAccountGrant> _grants = {};
  Map<String, String> _loggedInAccounts = const {};
  bool _membershipReady = false;
  String? _currentTelegramId;
  final Map<String, int> _revisions = {};
  Future<void>? _pending;
  Timer? _expiryTimer;
  List<Object?>? _lastPresentation;
  bool _listening = false;
  final Map<String, String> _verifiedTransactionScopes = {};

  PlusStatus status = PlusStatus.unknown;
  bool lifetime = false;
  DateTime? expiresAt;
  String? subscriptionStore;
  String? subscriptionProduct;
  String _environment = defaultEnvironment;
  String get environment => _environment;
  String? sourceTelegramId;
  String? sourceDisplayName;
  bool get deviceActive => sourceTelegramId != null;
  bool get active => deviceActive;
  bool get currentAccountActive =>
      _currentTelegramId != null &&
      (_grants[_currentTelegramId]?.activeAt() ?? false);
  bool canSyncDiscovery(String account) =>
      account == _currentTelegramId &&
      (_grants[account]?.permitsDiscoverySync(account) ?? false);
  bool get currentAccountSandbox =>
      currentAccountActive &&
      _grants[_currentTelegramId]?.environment == 'sandbox';
  bool get sharedFromDeviceAccount => deviceActive && !currentAccountActive;
  bool get allowNavoAds =>
      shouldAllowNavoAds(status: status, verifiedActive: active);
  bool get requiresStoreRecovery {
    final id = PlusIdentityService.shared.telegramId;
    final grant = id == null ? null : _grants[id];
    return isAppleStorePlatform &&
        grant?.environment == 'sandbox' &&
        (grant?.activeAt() ?? false);
  }

  Set<String> get deviceAccountIds => Set.unmodifiable(_participants);

  Set<String> get _participants {
    if (_membershipReady) return _loggedInAccounts.keys.toSet();
    final verified = PlusIdentityService.shared.verifiedTelegramIds;
    return verified.isEmpty ? _grants.keys.toSet() : verified;
  }

  Future<void> initialize() async {
    if (!_listening) {
      PlusIdentityService.shared.addListener(_identityChanged);
      _listening = true;
    }
    await _loadKnownGrants();
  }

  Future<void> setDeviceAccounts(
    Map<String, String> accounts, {
    required String? currentTelegramId,
  }) async {
    final removed = _participants.where((id) => !accounts.containsKey(id));
    for (final id in removed) {
      _revisions[id] = (_revisions[id] ?? 0) + 1;
      _verifiedTransactionScopes.remove(id);
    }
    _membershipReady = true;
    _loggedInAccounts = Map.unmodifiable(accounts);
    _currentTelegramId = currentTelegramId;
    PlusIdentityService.shared.activateTelegramId(currentTelegramId);
    await PlusIdentityService.shared.retainLoggedInAccounts(
      accounts.keys.toSet(),
    );
    _grants.removeWhere((id, _) => !accounts.containsKey(id));
    for (final id in PlusIdentityService.shared.verifiedTelegramIds) {
      if (accounts.containsKey(id) && !_grants.containsKey(id)) {
        await _loadGrant(id);
      }
    }
    _recompute();
  }

  Future<void> _loadKnownGrants() async {
    for (final id in PlusIdentityService.shared.verifiedTelegramIds) {
      if (!_membershipReady || _loggedInAccounts.containsKey(id)) {
        await _loadGrant(id);
      }
    }
    _recompute();
  }

  Future<void> _loadGrant(String telegramId) async {
    final identity = PlusIdentityService.shared;
    final session = identity.sessionFor(telegramId);
    final owner = (session?['user'] as Map?)?['id'] as String?;
    if (owner == null) return;
    final cachedScope = await _storage.read(key: 'navo.plus.scope.$owner');
    final runtime = await PlusStoreEnvironment.current();
    final environment = selectPlusEntitlementScope(
      configured: defaultEnvironment,
      cached: cachedScope,
      enforceAppleRuntime: isAppleStorePlatform,
      runtime: runtime,
    );
    final raw = await _storage.read(
      key: 'navo.plus.entitlement.$environment.$owner',
    );
    if (raw == null) return;
    try {
      final cached = jsonDecode(raw);
      if (cached is Map) {
        final result = Map<dynamic, dynamic>.from(cached);
        result['environment'] ??= environment;
        _grants[telegramId] = PlusAccountGrant.fromResult(
          telegramId: telegramId,
          owner: owner,
          result: result,
        );
      }
    } on FormatException {
      // Invalid cache is ignored; the authenticated refresh replaces it.
    }
  }

  void _identityChanged() {
    final identity = PlusIdentityService.shared;
    final id = identity.telegramId;
    if (id != null) _currentTelegramId = id;
    final verified = identity.verifiedTelegramIds;
    for (final removed
        in _grants.keys.where((id) => !verified.contains(id)).toList()) {
      _grants.remove(removed);
      _revisions[removed] = (_revisions[removed] ?? 0) + 1;
      _verifiedTransactionScopes.remove(removed);
    }
    _recompute();
    unawaited(_loadKnownGrants());
  }

  Future<void> refresh() =>
      _pending ??= _fetchAll().whenComplete(() => _pending = null);

  Future<void> _fetchAll() async {
    final identity = PlusIdentityService.shared;
    final ids = identity.verifiedTelegramIds
        .where(_participants.contains)
        .toList();
    await Future.wait(ids.map(_fetch));
    _recompute();
  }

  Future<void> _fetch(String telegramId) async {
    final identity = PlusIdentityService.shared;
    final session = identity.sessionFor(telegramId);
    final owner = (session?['user'] as Map?)?['id'] as String?;
    if (owner == null) return;
    final revision = _revisions[telegramId] ?? 0;
    try {
      final cachedScope = await _storage.read(key: 'navo.plus.scope.$owner');
      final runtime = await PlusStoreEnvironment.current();
      final requestedScope = selectPlusEntitlementScope(
        configured: defaultEnvironment,
        cached: isAppleStorePlatform ? null : cachedScope,
        verifiedTransactionScope: _verifiedTransactionScopes[telegramId],
        enforceAppleRuntime: isAppleStorePlatform,
        runtime: runtime,
      );
      final result = await identity.requestForTelegram(
        telegramId,
        'plus/entitlement',
        {'environment': requestedScope, 'entitlementVersion': 2},
      );
      if ((_revisions[telegramId] ?? 0) != revision ||
          !_participants.contains(telegramId)) {
        return;
      }
      await apply(result, telegramId: telegramId, expectedRevision: revision);
    } catch (_) {
      final old = _grants[telegramId];
      if (old != null && !old.activeAt()) {
        _grants[telegramId] = PlusAccountGrant(
          telegramId: old.telegramId,
          owner: old.owner,
          environment: old.environment,
          active: old.active,
          lifetime: old.lifetime,
          expiresAt: old.expiresAt,
          subscriptionStore: old.subscriptionStore,
          subscriptionProduct: old.subscriptionProduct,
          status: PlusStatus.unavailable,
        );
      }
    }
  }

  Future<void> apply(
    Map<String, dynamic> result, {
    String? telegramId,
    bool verifiedTransaction = false,
    int? expectedRevision,
  }) async {
    if (!const {'production', 'sandbox'}.contains(result['environment'])) {
      throw StateError('plusRequestFailed');
    }
    final identity = PlusIdentityService.shared;
    final id = telegramId ?? identity.telegramId ?? '__local_test__';
    final session = identity.sessionFor(id);
    final owner = (session?['user'] as Map?)?['id'] as String? ?? id;
    if (expectedRevision != null && expectedRevision != (_revisions[id] ?? 0)) {
      return;
    }
    final scope = result['environment'] as String;
    final runtime = await PlusStoreEnvironment.current();
    if (!canApplyPlusEntitlement(
      scope: scope,
      enforceAppleRuntime: isAppleStorePlatform,
      runtime: runtime,
      verifiedTransaction: verifiedTransaction,
      verifiedTransactionScope: _verifiedTransactionScopes[id],
    )) {
      throw StateError('plusWrongEnvironment');
    }
    if (verifiedTransaction && id != identity.telegramId) {
      throw StateError('plusBind');
    }
    final verified = result['active'] == true;
    if (verifiedTransaction && verified) {
      _verifiedTransactionScopes[id] = scope;
    } else if (!verified && _verifiedTransactionScopes[id] == scope) {
      _verifiedTransactionScopes.remove(id);
    } else if (verified && scope == 'production') {
      _verifiedTransactionScopes[id] = 'production';
    }
    final revision = (_revisions[id] ?? 0) + 1;
    _revisions[id] = revision;
    final grant = PlusAccountGrant.fromResult(
      telegramId: id,
      owner: owner,
      result: result,
    );
    await _storage.write(
      key: 'navo.plus.entitlement.$scope.$owner',
      value: jsonEncode(grant.toJson()),
    );
    if ((_revisions[id] ?? 0) != revision) return;
    await _storage.write(key: 'navo.plus.scope.$owner', value: scope);
    if ((_revisions[id] ?? 0) != revision) return;
    _grants[id] = grant;
    _recompute();
  }

  void _recompute() {
    _expiryTimer?.cancel();
    final candidates = _grants.entries
        .where((entry) => _participants.contains(entry.key))
        .map((entry) => entry.value)
        .toList();
    final selected = selectDevicePlusGrant(candidates);
    sourceTelegramId = selected?.telegramId;
    sourceDisplayName = selected == null
        ? null
        : _loggedInAccounts[selected.telegramId] ??
              PlusIdentityService.shared
                  .sessionFor(selected.telegramId)?['navo_display_name']
                  ?.toString();
    lifetime = selected?.lifetime ?? false;
    expiresAt = selected?.expiresAt;
    subscriptionStore = selected?.subscriptionStore;
    subscriptionProduct = selected?.subscriptionProduct;
    _environment = selected?.environment ?? defaultEnvironment;
    status = selected != null
        ? PlusStatus.active
        : candidates.any((grant) => grant.status == PlusStatus.unavailable)
        ? PlusStatus.unavailable
        : _membershipReady || candidates.isNotEmpty
        ? PlusStatus.free
        : PlusStatus.unknown;
    // A personal sync grant can expire before the shared device grant.
    final now = DateTime.now();
    final expiries =
        candidates
            .where((g) => !g.lifetime && g.activeAt(now) && g.expiresAt != null)
            .map((g) => g.expiresAt!)
            .toList()
          ..sort();
    if (expiries.isNotEmpty) {
      final delay = expiries.first.difference(now);
      if (delay > Duration.zero) {
        _expiryTimer = Timer(delay, () {
          _recompute();
          unawaited(refresh());
        });
      }
    }
    final presentation = <Object?>[
      status,
      lifetime,
      expiresAt,
      subscriptionStore,
      subscriptionProduct,
      environment,
      sourceTelegramId,
      sourceDisplayName,
      _currentTelegramId,
      currentAccountActive,
      currentAccountSandbox,
      requiresStoreRecovery,
      ...(_participants.toList()..sort()),
    ];
    if (!listEquals(_lastPresentation, presentation)) {
      _lastPresentation = presentation;
      notifyListeners();
    }
  }
}

bool plusGrantActive({
  required bool verified,
  required bool lifetime,
  required DateTime? expiresAt,
  DateTime? now,
}) =>
    verified &&
    (lifetime ||
        (expiresAt != null && expiresAt.isAfter(now ?? DateTime.now())));
