//
//  proxy_auto_switch.dart
//
//  When enabled, picks the fastest proxy on turn-on and fails over if TDLib
//  stays stuck in connectionStateConnectingToProxy.
//

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../tdlib/connection_status.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import 'proxy_catalog.dart';
import 'proxy_config.dart';
import 'proxy_ownership_store.dart';
import 'proxy_ping_coordinator.dart';
import 'web_proxy/web_proxy_store.dart';

class ProxyAutoSwitch {
  ProxyAutoSwitch._();
  static final ProxyAutoSwitch shared = ProxyAutoSwitch._();

  static const _stuckThreshold = Duration(seconds: 10);
  static const _cooldown = Duration(seconds: 30);

  final TdClient _client = TdClient.shared;
  Timer? _stuckTimer;
  (int, int)? _stuckScope;
  int _selectionVersion = 0;
  bool _enabled = false;
  bool _switching = false;
  bool _listening = false;
  DateTime? _lastSwitchAt;

  bool get enabled => _enabled;

  Future<void> ensureStarted() async {
    if (_listening) return;
    _listening = true;
    _enabled = await ProxyConfig.loadAutoSwitch();
    await ConnectionStatus.shared.ensureStarted();
    ConnectionStatus.shared.addListener(_onConnectionStatus);
    _onConnectionStatus();
    debugPrint('🌐 [Navo] ProxyAutoSwitch started (enabled=$_enabled)');
  }

  Future<void> setEnabled(bool value) async {
    await ensureStarted();
    if (_enabled == value) return;
    _selectionVersion++;
    _enabled = value;
    await ProxyConfig.saveAutoSwitch(value);
    _stuckTimer?.cancel();
    _stuckTimer = null;
    if (value) {
      await selectFastest(force: true);
    }
  }

  /// User picked / cleared a proxy in the list — suppress immediate full-list
  /// failover ping while the new choice is connecting.
  void markManualSelection() {
    _selectionVersion++;
    _lastSwitchAt = DateTime.now();
    _stuckTimer?.cancel();
    _stuckTimer = null;
  }

  void _onConnectionStatus() {
    if (!_enabled) return;
    final scope = (
      _client.requestClientId,
      ConnectionStatus.shared.pathGeneration,
    );
    if (_stuckScope != scope) {
      _stuckTimer?.cancel();
      _stuckTimer = null;
      _stuckScope = scope;
    }
    final state = ConnectionStatus.shared.state;
    if (state == TdConnectionKind.ready) {
      _stuckTimer?.cancel();
      _stuckTimer = null;
      return;
    }
    if (state == TdConnectionKind.connectingToProxy) {
      _stuckTimer ??= Timer(_stuckThreshold, () {
        _stuckTimer = null;
        unawaited(selectFastest(excludeCurrent: true));
      });
      return;
    }
    _stuckTimer?.cancel();
    _stuckTimer = null;
  }

  /// Pings configured and built-in proxies together and enables the fastest
  /// successful one. Catalog entries remain read-only unless one wins.
  Future<Map<String, dynamic>?> selectFastest({
    bool force = false,
    bool excludeCurrent = false,
  }) async {
    if (!_enabled && !force) return null;
    final selected = _client.desiredProxy ?? await ProxyConfig.load();
    if (selected.enabled && selected.isWebProxy) return null;
    await WebProxyStore.load();
    if (_switching) return null;
    final last = _lastSwitchAt;
    if (!force && last != null && DateTime.now().difference(last) < _cooldown) {
      return null;
    }

    final selectionVersion = _selectionVersion;
    _switching = true;
    String? reservedCatalogKey;
    var rollbackCatalogReservation = false;
    var keepCatalogReservation = false;
    try {
      final accountSlot = _client.activeSlot;
      final clientId = _client.requestClientId;
      final recoveryGeneration = _client.recoveryGeneration;
      final pathGeneration = ConnectionStatus.shared.pathGeneration;
      final proxySelection = _client.proxySelectionVersion;
      if (clientId == 0) return null;
      bool isCurrent() =>
          selectionVersion == _selectionVersion &&
          proxySelection == _client.proxySelectionVersion &&
          _client.isClientActiveForSlot(accountSlot, clientId) &&
          recoveryGeneration == _client.recoveryGeneration &&
          pathGeneration == ConnectionStatus.shared.pathGeneration;
      final proxiesRequest = _client
          .queryTo({'@type': 'getProxies'}, clientId)
          .timeout(const Duration(seconds: 8));
      final catalogRequest = ProxyCatalog.fetch().catchError(
        (_) => const <ProxyCatalogEntry>[],
      );
      final res = await proxiesRequest;
      final catalog = await catalogRequest;
      final proxies = res.objects('proxies') ?? const <Map<String, dynamic>>[];
      var ownership = await ProxyOwnershipStore.shared.load();
      if (!ownership.migrationComplete && catalog.isNotEmpty) {
        ownership = await ProxyOwnershipStore.shared.migrateCatalogMatches(
          proxies: proxies,
          catalog: catalog,
        );
      }
      ProxyConfig? currentConfig;
      for (final proxy in proxies) {
        if (proxy.boolean('is_enabled') ?? false) {
          currentConfig = ProxyConfig.fromTdProxy(proxy);
          break;
        }
      }
      final currentKey = currentConfig?.pingIdentity;
      final targets = <ProxyPingTarget>[];
      final seen = <String>{};
      for (var i = 0; i < proxies.length; i++) {
        final proxy = proxies[i];
        final id = proxy.integer('id') ?? 0;
        if (id <= 0) continue;
        final config = ProxyConfig.fromTdProxy(proxy);
        if (WebProxyStore.isRuntimeRecord(proxy)) continue;
        if (excludeCurrent && config.pingIdentity == currentKey) continue;
        if (!seen.add(config.pingIdentity)) continue;
        targets.add(
          ProxyPingTarget(
            config: config,
            source:
                ownership.ownershipOf(config.pingIdentity) ==
                    ProxyOwnership.catalogManaged
                ? ProxyPingTargetSource.catalog
                : ProxyPingTargetSource.user,
            tdProxyId: id,
            originalIndex: i,
          ),
        );
      }
      for (var i = 0; i < catalog.length; i++) {
        final config = catalog[i].config;
        if (config.isWebProxy) continue;
        if (excludeCurrent && config.pingIdentity == currentKey) continue;
        if (!seen.add(config.pingIdentity)) continue;
        targets.add(
          ProxyPingTarget(
            config: config,
            source: ProxyPingTargetSource.catalog,
            originalIndex: proxies.length + i,
          ),
        );
      }
      if (targets.isEmpty) return null;

      final batch = ProxyPingCoordinator.shared.startBatch(
        targets,
        clientId: clientId,
        recoveryGeneration: recoveryGeneration,
        pathGeneration: pathGeneration,
        force: force,
        source: 'autoSwitch',
        isCurrent: isCurrent,
      );
      final results = await batch.done;
      if (!isCurrent()) return null;
      ProxyPingSnapshot? best;
      for (final snapshot in results.values) {
        if (!snapshot.result.ok) continue;
        if (best == null ||
            snapshot.result.milliseconds < best.result.milliseconds) {
          best = snapshot;
        }
      }
      if (best == null) {
        debugPrint('🌐 [Navo] ProxyAutoSwitch: no reachable proxy');
        return null;
      }
      final config = best.target.config.copy(enabled: true);
      final catalogWinner = best.target.source == ProxyPingTargetSource.catalog;
      if (catalogWinner) {
        final before = ownership.ownershipOf(config.pingIdentity);
        final reserved = await ProxyOwnershipStore.shared.markCatalogManaged(
          config.pingIdentity,
          reusedExisting: best.target.tdProxyId != null,
        );
        if (before == null &&
            reserved.ownershipOf(config.pingIdentity) ==
                ProxyOwnership.catalogManaged) {
          reservedCatalogKey = config.pingIdentity;
          rollbackCatalogReservation = true;
        }
      }
      if (config.pingIdentity == currentKey) {
        if (!isCurrent()) {
          ProxyOwnershipDiagnostics.staleRejected += 1;
          return null;
        }
        if (catalogWinner) {
          await ProxyOwnershipStore.shared.adoptCatalogManaged({
            config.pingIdentity,
            if (currentConfig != null) currentConfig.pingIdentity,
          });
          keepCatalogReservation = true;
        } else {
          await ProxyOwnershipStore.shared.markUserOwned(config.pingIdentity);
        }
        await ProxyOwnershipStore.shared.cleanupInactive(
          _client,
          keepIdentity: config.pingIdentity,
          recoveryGeneration: recoveryGeneration,
        );
        return best.target.tdProxyId == null
            ? null
            : proxies.firstWhere(
                (proxy) => proxy.integer('id') == best!.target.tdProxyId,
                orElse: () => const <String, dynamic>{},
              );
      }
      if (!isCurrent()) return null;
      if (catalogWinner) {
        final report = await _client.applyCatalogProxyConfig(
          config,
          isCurrent: isCurrent,
        );
        await ProxyOwnershipStore.shared.adoptCatalogManaged({
          config.pingIdentity,
          for (final record in report.records)
            if (record.identity != null && (record.created || record.enabled))
              record.identity!,
        });
        keepCatalogReservation = report.records.any(
          (record) => record.created || record.enabled,
        );
        if (!(report.forClient(clientId)?.enabled ?? false)) {
          throw StateError('Active TDLib client did not enable proxy');
        }
      } else {
        await _client.applyProxyConfig(config, isCurrent: isCurrent);
      }
      if (!isCurrent()) {
        ProxyOwnershipDiagnostics.staleRejected += 1;
        return null;
      }
      if (!catalogWinner) {
        await ProxyOwnershipStore.shared.markUserOwned(config.pingIdentity);
      }
      if (!isCurrent()) return null;
      await ProxyConfig.save(config);
      await ProxyOwnershipStore.shared.cleanupInactive(
        _client,
        keepIdentity: config.pingIdentity,
        recoveryGeneration: recoveryGeneration,
      );
      _lastSwitchAt = DateTime.now();
      debugPrint(
        '🌐 [Navo] ProxyAutoSwitch enabled fastest reachable proxy '
        '(${best.result.milliseconds}ms)',
      );
      final refreshed = await _client
          .queryTo({'@type': 'getProxies'}, clientId)
          .timeout(const Duration(seconds: 8));
      for (final proxy
          in refreshed.objects('proxies') ?? const <Map<String, dynamic>>[]) {
        if (config.matchesTdProxy(proxy)) return proxy;
      }
      return null;
    } catch (error) {
      if (rollbackCatalogReservation &&
          !keepCatalogReservation &&
          reservedCatalogKey != null) {
        await ProxyOwnershipStore.shared.forget(reservedCatalogKey);
      }
      // Never include a TDLib error payload here: depending on the failing
      // request it may contain proxy credentials.
      debugPrint('🌐 [Navo] ProxyAutoSwitch failed: ${error.runtimeType}');
      return null;
    } finally {
      _switching = false;
    }
  }
}
