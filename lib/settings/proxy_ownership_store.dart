//
//  proxy_ownership_store.dart
//
//  App-level ownership for TDLib proxy records. TDLib must persist a proxy
//  before it can be enabled; this store distinguishes those implementation
//  records from proxies the user explicitly chose to keep.
//

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import 'proxy_catalog.dart';
import 'proxy_config.dart';

enum ProxyOwnership { catalogManaged, userOwned }

bool proxyDisplaysInMine(
  ProxyOwnershipSnapshot ownership,
  String identity, {
  bool matchesCatalog = false,
}) {
  // Catalog membership owns presentation. A proxy that is present in the
  // current built-in directory must stay in that directory on every device,
  // even if an older desktop build recorded the same TDLib proxy as
  // user-owned. Otherwise identical catalogs render different row counts from
  // device-local ownership history.
  if (matchesCatalog) return false;
  final value = ownership.ownershipOf(identity);
  if (value == ProxyOwnership.userOwned) return true;
  if (value == ProxyOwnership.catalogManaged) return false;
  return true;
}

bool catalogEntryDisplaysInCatalog(
  ProxyOwnershipSnapshot ownership,
  String identity,
) {
  // Ownership controls whether Navo may clean up the TDLib record; it must not
  // remove a server-provided entry from the built-in catalog UI.
  return true;
}

bool catalogManagedRecordIsRepresented({
  required String identity,
  required int? proxyId,
  required Set<String> representedIdentities,
  required Set<int> representedProxyIds,
}) =>
    representedIdentities.contains(identity) ||
    (proxyId != null && representedProxyIds.contains(proxyId));

@immutable
class ProxyCleanupPlan {
  const ProxyCleanupPlan({
    required this.proxyIdsToRemove,
    required this.survivingIdentities,
  });

  final List<int> proxyIdsToRemove;
  final Set<String> survivingIdentities;
}

ProxyCleanupPlan planManagedProxyCleanup({
  required Iterable<Map<String, dynamic>> proxies,
  required Set<String> managedIdentities,
  String? keepIdentity,
}) {
  final ids = <int>[];
  final surviving = <String>{};
  for (final proxy in proxies) {
    final key = ProxyConfig.fromTdProxy(proxy).pingIdentity;
    if (!managedIdentities.contains(key)) continue;
    final enabled = proxy.boolean('is_enabled') ?? false;
    final id = proxy.integer('id');
    if (key == keepIdentity || enabled || id == null) {
      surviving.add(key);
    } else {
      ids.add(id);
    }
  }
  return ProxyCleanupPlan(
    proxyIdsToRemove: List.unmodifiable(ids),
    survivingIdentities: Set.unmodifiable(surviving),
  );
}

@immutable
class ProxyOwnershipSnapshot {
  const ProxyOwnershipSnapshot({
    this.catalogManaged = const <String>{},
    this.userOwned = const <String>{},
    this.migrationComplete = false,
  });

  final Set<String> catalogManaged;
  final Set<String> userOwned;
  final bool migrationComplete;

  ProxyOwnership? ownershipOf(String identity) {
    if (userOwned.contains(identity)) return ProxyOwnership.userOwned;
    if (catalogManaged.contains(identity)) {
      return ProxyOwnership.catalogManaged;
    }
    return null;
  }
}

class ProxyOwnershipDiagnostics {
  ProxyOwnershipDiagnostics._();

  static int managedCreated = 0;
  static int existingReused = 0;
  static int promotedToUser = 0;
  static int cleaned = 0;
  static int cleanupFailed = 0;
  static int orphanRepaired = 0;
  static int actualIdentityAdopted = 0;
  static int staleRejected = 0;

  static Map<String, int> get debugSnapshot => {
    'managedCreated': managedCreated,
    'existingReused': existingReused,
    'promotedToUser': promotedToUser,
    'cleaned': cleaned,
    'cleanupFailed': cleanupFailed,
    'orphanRepaired': orphanRepaired,
    'actualIdentityAdopted': actualIdentityAdopted,
    'staleRejected': staleRejected,
  };

  @visibleForTesting
  static void reset() {
    managedCreated = 0;
    existingReused = 0;
    promotedToUser = 0;
    cleaned = 0;
    cleanupFailed = 0;
    orphanRepaired = 0;
    actualIdentityAdopted = 0;
    staleRejected = 0;
  }
}

class ProxyOwnershipStore {
  ProxyOwnershipStore._();

  static final ProxyOwnershipStore shared = ProxyOwnershipStore._();
  static const _managedKey = 'navo.proxy.ownership.managed.v1';
  static const _userKey = 'navo.proxy.ownership.user.v1';
  static const _migrationKey = 'navo.proxy.ownership.migrated.v1';

  final Set<String> _managed = {};
  final Set<String> _user = {};
  Future<void> _tail = Future.value();
  bool _loaded = false;
  bool _migrationComplete = false;

  Future<ProxyOwnershipSnapshot> load() => _serialized(() async {
    await _ensureLoaded();
    return _snapshot;
  });

  Future<ProxyOwnershipSnapshot> migrateCatalogMatches({
    required Iterable<Map<String, dynamic>> proxies,
    required Iterable<ProxyCatalogEntry> catalog,
  }) => _serialized(() async {
    await _ensureLoaded();
    if (_migrationComplete || catalog.isEmpty) return _snapshot;
    final catalogKeys = {
      for (final entry in catalog) entry.config.pingIdentity,
    };
    var changed = false;
    for (final proxy in proxies) {
      final key = ProxyConfig.fromTdProxy(proxy).pingIdentity;
      if (_user.contains(key)) continue;
      if (catalogKeys.contains(key)) {
        changed = _managed.add(key) || changed;
      } else {
        changed = _user.add(key) || changed;
      }
    }
    _migrationComplete = true;
    await _persist();
    if (changed) ProxyOwnershipDiagnostics.orphanRepaired += 1;
    return _snapshot;
  });

  Future<ProxyOwnershipSnapshot> markCatalogManaged(
    String identity, {
    bool reusedExisting = false,
  }) => _serialized(() async {
    await _ensureLoaded();
    if (_user.contains(identity)) return _snapshot;
    final added = _managed.add(identity);
    if (added) {
      if (reusedExisting) {
        ProxyOwnershipDiagnostics.existingReused += 1;
      } else {
        ProxyOwnershipDiagnostics.managedCreated += 1;
      }
      await _persist();
    }
    return _snapshot;
  });

  /// Takes ownership of the exact records returned by TDLib after a catalog
  /// selection. This intentionally overrides an earlier best-effort migration
  /// classification: a record proven to have been created/reused by this
  /// catalog transaction must never remain visible under "My proxies".
  Future<ProxyOwnershipSnapshot> adoptCatalogManaged(
    Iterable<String> identities,
  ) => _serialized(() async {
    await _ensureLoaded();
    var changed = false;
    for (final identity in identities.toSet()) {
      if (identity.isEmpty) continue;
      final wasUser = _user.remove(identity);
      final added = _managed.add(identity);
      if (wasUser || added) {
        changed = true;
        ProxyOwnershipDiagnostics.actualIdentityAdopted += 1;
      }
    }
    if (changed) await _persist();
    return _snapshot;
  });

  Future<ProxyOwnershipSnapshot> markUserOwned(String identity) =>
      _serialized(() async {
        await _ensureLoaded();
        final promoted = _managed.remove(identity);
        final added = _user.add(identity);
        if (promoted) ProxyOwnershipDiagnostics.promotedToUser += 1;
        if (promoted || added) await _persist();
        return _snapshot;
      });

  Future<ProxyOwnershipSnapshot> replaceUserIdentity(
    String? previousIdentity,
    String identity,
  ) => _serialized(() async {
    await _ensureLoaded();
    if (previousIdentity != null && previousIdentity != identity) {
      _user.remove(previousIdentity);
      _managed.remove(previousIdentity);
    }
    _managed.remove(identity);
    _user.add(identity);
    await _persist();
    return _snapshot;
  });

  Future<ProxyOwnershipSnapshot> forget(String identity) =>
      _serialized(() async {
        await _ensureLoaded();
        final changed = _managed.remove(identity) | _user.remove(identity);
        if (changed) await _persist();
        return _snapshot;
      });

  /// Removes inactive app-managed TDLib records after the replacement is
  /// confirmed on each client. User-owned records are never touched.
  Future<ProxyOwnershipSnapshot> cleanupInactive(
    TdClient client, {
    String? keepIdentity,
    required int recoveryGeneration,
  }) => _serialized(() async {
    await _ensureLoaded();
    if (_managed.isEmpty) return _snapshot;
    final managedAtStart = Set<String>.from(_managed);
    // A WEB selection has no matching public TDLib record: its native record
    // is a temporary loopback projection. Preserve the explicitly kept identity.
    final surviving = <String>{
      if (keepIdentity != null && managedAtStart.contains(keepIdentity))
        keepIdentity,
    };
    var allClientsObserved = true;
    var observedClient = false;

    for (final slot in client.configuredSlots) {
      final clientId = client.clientId(slot);
      if (clientId == null || clientId == 0) {
        allClientsObserved = false;
        continue;
      }
      try {
        observedClient = true;
        final response = await client
            .queryTo({'@type': 'getProxies'}, clientId)
            .timeout(const Duration(seconds: 8));
        if (client.recoveryGeneration != recoveryGeneration) {
          ProxyOwnershipDiagnostics.staleRejected += 1;
          return _snapshot;
        }
        final proxies =
            response.objects('proxies') ?? const <Map<String, dynamic>>[];
        final plan = planManagedProxyCleanup(
          proxies: proxies,
          managedIdentities: managedAtStart,
          keepIdentity: keepIdentity,
        );
        surviving.addAll(plan.survivingIdentities);
        for (final id in plan.proxyIdsToRemove) {
          await client
              .queryTo({'@type': 'removeProxy', 'proxy_id': id}, clientId)
              .timeout(const Duration(seconds: 8));
          ProxyOwnershipDiagnostics.cleaned += 1;
        }
      } catch (_) {
        allClientsObserved = false;
        ProxyOwnershipDiagnostics.cleanupFailed += 1;
      }
    }

    if (client.recoveryGeneration != recoveryGeneration) {
      ProxyOwnershipDiagnostics.staleRejected += 1;
      return _snapshot;
    }
    if (allClientsObserved && observedClient) {
      _managed
        ..removeAll(managedAtStart)
        ..addAll(surviving);
      await _persist();
    }
    return _snapshot;
  });

  ProxyOwnershipSnapshot get _snapshot => ProxyOwnershipSnapshot(
    catalogManaged: Set.unmodifiable(_managed),
    userOwned: Set.unmodifiable(_user),
    migrationComplete: _migrationComplete,
  );

  Future<void> _ensureLoaded() async {
    if (_loaded) return;
    final prefs = await SharedPreferences.getInstance();
    _managed.addAll(prefs.getStringList(_managedKey) ?? const []);
    _user.addAll(prefs.getStringList(_userKey) ?? const []);
    _managed.removeAll(_user);
    _migrationComplete = prefs.getBool(_migrationKey) ?? false;
    _loaded = true;
  }

  Future<void> _persist() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_managedKey, _managed.toList(growable: false));
    await prefs.setStringList(_userKey, _user.toList(growable: false));
    await prefs.setBool(_migrationKey, _migrationComplete);
  }

  Future<T> _serialized<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _tail = _tail.then((_) async {
      try {
        completer.complete(await action());
      } catch (error, stack) {
        completer.completeError(error, stack);
      }
    });
    return completer.future;
  }

  @visibleForTesting
  Future<void> resetForTest() => _serialized(() async {
    _loaded = true;
    _migrationComplete = false;
    _managed.clear();
    _user.clear();
    await _persist();
  });
}
