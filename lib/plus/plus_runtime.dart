import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:realtime_client/realtime_client.dart';

import '../resource/resource_api.dart';
import '../app/coalescing_task_runner.dart';
import '../app/visual_activity.dart';
import 'plus_entitlement_store.dart';
import 'plus_identity_service.dart';
import 'plus_purchase_service.dart';
import 'realtime_refresh_fallback.dart';

class PlusRuntime with WidgetsBindingObserver {
  PlusRuntime()
    : _initializeOverride = null,
      _accountsOverride = null,
      _realtimeOverride = null;

  @visibleForTesting
  PlusRuntime.forTesting({
    required Future<void> Function() initializeRuntime,
    required Future<void> Function(Map<String, String>, String?) syncAccounts,
    required Future<void> Function() syncRealtime,
  }) : _initializeOverride = initializeRuntime,
       _accountsOverride = syncAccounts,
       _realtimeOverride = syncRealtime;

  final Future<void> Function()? _initializeOverride;
  final Future<void> Function(Map<String, String>, String?)? _accountsOverride;
  final Future<void> Function()? _realtimeOverride;
  static final shared = PlusRuntime();
  Future<void>? _initializing;
  final Map<String, RealtimeClient> _realtime = {};
  final Map<String, String> _realtimeOwners = {};
  late final _accountSync = CoalescingTaskRunner(_syncDeviceAccounts);
  late final _realtimeSync = CoalescingTaskRunner(_syncRealtime);
  ({Map<String, String> accounts, String? currentId})? _desiredAccounts;
  int _realtimeRevision = 0;
  bool _foreground = true;
  final Set<String> _subscribed = {};
  late final _refreshFallback = RealtimeRefreshFallback(
    () => PlusEntitlementStore.shared.refresh(),
  );
  // PlusRuntime is an app-lifetime singleton; this stream lives with it.
  // ignore: cancel_subscriptions
  StreamSubscription<List<ConnectivityResult>>? _network;
  Future<void> initialize() => _initializing ??=
      (_initializeOverride?.call() ?? _start()).catchError((Object e) {
        _initializing = null;
        throw e;
      });
  Future<void> _start() async {
    await PlusIdentityService.shared.initialize();
    await PlusEntitlementStore.shared.initialize();
    // Register StoreKit updates and finish any required current-entitlement
    // recovery before Realtime/connectivity can issue a production refresh.
    await PlusPurchaseService.shared.initialize();
    _foreground = isVisualForegroundLifecycle(
      WidgetsBinding.instance.lifecycleState,
    );
    PlusIdentityService.shared.addListener(() => unawaited(_connectRealtime()));
    unawaited(_connectRealtime());
    WidgetsBinding.instance.addObserver(this);
    _network ??= Connectivity().onConnectivityChanged.listen((results) {
      if (_foreground && !results.contains(ConnectivityResult.none)) {
        unawaited(_connectRealtime());
        unawaited(PlusEntitlementStore.shared.refresh());
        unawaited(PlusPurchaseService.shared.retryPending());
      }
    });
    if (_foreground) unawaited(PlusEntitlementStore.shared.refresh());
  }

  Future<void> updateDeviceAccounts(
    Map<String, String> accounts, {
    required String? currentTelegramId,
  }) {
    _desiredAccounts = (
      accounts: Map.unmodifiable(accounts),
      currentId: currentTelegramId,
    );
    return _accountSync.request();
  }

  Future<void> _syncDeviceAccounts() async {
    final desired = _desiredAccounts;
    if (desired == null) return;
    await initialize();
    if (desired != _desiredAccounts) return;
    if (_accountsOverride case final apply?) {
      await apply(desired.accounts, desired.currentId);
    } else {
      await PlusEntitlementStore.shared.setDeviceAccounts(
        desired.accounts,
        currentTelegramId: desired.currentId,
      );
    }
    await _connectRealtime();
    if (_foreground && _accountsOverride == null)
      unawaited(PlusEntitlementStore.shared.refresh());
  }

  Future<void> _connectRealtime() {
    _realtimeRevision++;
    return _realtimeSync.request();
  }

  Future<void> _syncRealtime() async {
    if (_realtimeOverride case final sync?) {
      await sync();
      return;
    }
    final revision = _realtimeRevision;
    _syncRefreshFallback();
    final identity = PlusIdentityService.shared;
    final desired = _foreground && ResourceApi.isConfigured
        ? identity.verifiedTelegramIds
              .where(PlusEntitlementStore.shared.deviceAccountIds.contains)
              .toSet()
        : <String>{};
    final stale = _realtime.keys
        .where(
          (id) =>
              !desired.contains(id) ||
              !_isDesiredAccount(id, _realtimeOwners[id] ?? ''),
        )
        .toList();
    for (final id in stale) {
      final old = _realtime.remove(id)!;
      _realtimeOwners.remove(id);
      _subscribed.remove(id);
      await old.removeAllChannels();
      await old.disconnect();
    }
    for (final telegramId in desired) {
      if (_realtime.containsKey(telegramId)) continue;
      final session = identity.sessionFor(telegramId);
      final owner = (session?['user'] as Map?)?['id'] as String?;
      if (owner == null) continue;
      try {
        final token = await identity.accessTokenFor(telegramId);
        if (revision != _realtimeRevision ||
            !_isDesiredAccount(telegramId, owner) ||
            token == null ||
            _realtime.containsKey(telegramId)) {
          continue;
        }
        final client = RealtimeClient(
          '${ResourceApi.baseUrl!.replaceFirst('https:', 'wss:').replaceFirst('http:', 'ws:')}/realtime/v1',
          params: {'apikey': ResourceApi.anonKey!},
          customAccessToken: () => identity.accessTokenFor(telegramId),
        );
        await client.setAuth(token);
        if (revision != _realtimeRevision ||
            !_isDesiredAccount(telegramId, owner)) {
          await client.disconnect();
          continue;
        }
        _realtime[telegramId] = client;
        _realtimeOwners[telegramId] = owner;
        client
            .channel('navo-plus-$owner')
            .onPostgresChanges(
              event: PostgresChangeEvent.all,
              schema: 'public',
              table: 'plus_signals',
              filter: PostgresChangeFilter(
                type: PostgresChangeFilterType.eq,
                column: 'owner',
                value: owner,
              ),
              callback: (payload) {
                if (_foreground &&
                    _realtime[telegramId] == client &&
                    _isDesiredAccount(telegramId, owner) &&
                    payload.newRecord['reason'] == 'purchase') {
                  unawaited(PlusEntitlementStore.shared.refresh());
                }
              },
            )
            .subscribe((status, error) {
              if (_realtime[telegramId] != client) return;
              if (status == RealtimeSubscribeStatus.subscribed) {
                _subscribed.add(telegramId);
                if (_foreground)
                  unawaited(PlusEntitlementStore.shared.refresh());
              } else {
                _subscribed.remove(telegramId);
              }
              _syncRefreshFallback();
            });
      } catch (_) {
        /* Resume/manual retry remains available; never block the app. */
      }
    }
    _syncRefreshFallback();
  }

  bool _isDesiredAccount(String telegramId, String owner) {
    final identity = PlusIdentityService.shared;
    return _foreground &&
        ResourceApi.isConfigured &&
        PlusEntitlementStore.shared.deviceAccountIds.contains(telegramId) &&
        (_desiredAccounts?.accounts.containsKey(telegramId) ?? true) &&
        identity.verifiedTelegramIds.contains(telegramId) &&
        (identity.sessionFor(telegramId)?['user'] as Map?)?['id'] == owner;
  }

  Map<String, int> get reconciliationSnapshot => {
    for (final entry in _accountSync.debugSnapshot.entries)
      'accounts_${entry.key}': entry.value,
    for (final entry in _realtimeSync.debugSnapshot.entries)
      'realtime_${entry.key}': entry.value,
  };

  void _syncRefreshFallback() {
    final ids = PlusIdentityService.shared.verifiedTelegramIds
        .where(PlusEntitlementStore.shared.deviceAccountIds.contains)
        .toSet();
    _refreshFallback.update(
      foreground: _foreground,
      hasAccounts: ResourceApi.isConfigured && ids.isNotEmpty,
      allSubscribed: ids.every(_subscribed.contains),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final foreground = isVisualForegroundLifecycle(state);
    if (foreground == _foreground) return;
    _foreground = foreground;
    _syncRefreshFallback();
    unawaited(_connectRealtime());
    if (_foreground) {
      unawaited(PlusEntitlementStore.shared.refresh());
      unawaited(PlusPurchaseService.shared.retryPending());
    }
  }
}
