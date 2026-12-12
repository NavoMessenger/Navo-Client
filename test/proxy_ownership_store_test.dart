import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/settings/proxy_catalog.dart';
import 'package:navo/settings/proxy_config.dart';
import 'package:navo/settings/proxy_ownership_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

ProxyConfig proxy({String secret = 'aabb', String server = 'proxy.example'}) =>
    ProxyConfig(
      configured: true,
      enabled: false,
      type: 'mtproto',
      server: server,
      port: 443,
      secret: secret,
    );

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    ProxyOwnershipDiagnostics.reset();
    await ProxyOwnershipStore.shared.resetForTest();
  });

  test('managed identity is persisted without proxy credentials', () async {
    final config = proxy(secret: 'private-secret');
    final snapshot = await ProxyOwnershipStore.shared.markCatalogManaged(
      config.pingIdentity,
    );
    expect(
      snapshot.ownershipOf(config.pingIdentity),
      ProxyOwnership.catalogManaged,
    );
    final prefs = await SharedPreferences.getInstance();
    final persisted = prefs
        .getStringList('navo.proxy.ownership.managed.v1')!
        .single;
    expect(persisted, config.pingIdentity);
    expect(persisted, isNot(contains('private-secret')));
    expect(persisted, hasLength(64));
  });

  test(
    'saving a managed proxy promotes the same identity to user-owned',
    () async {
      final key = proxy().pingIdentity;
      await ProxyOwnershipStore.shared.markCatalogManaged(key);
      final snapshot = await ProxyOwnershipStore.shared.markUserOwned(key);
      expect(snapshot.catalogManaged, isNot(contains(key)));
      expect(snapshot.userOwned, contains(key));
      expect(ProxyOwnershipDiagnostics.promotedToUser, 1);
    },
  );

  test(
    'catalog membership stays stable across device-local ownership history',
    () async {
      final key = proxy().pingIdentity;
      final managed = await ProxyOwnershipStore.shared.markCatalogManaged(key);
      expect(proxyDisplaysInMine(managed, key, matchesCatalog: true), isFalse);
      expect(catalogEntryDisplaysInCatalog(managed, key), isTrue);

      final saved = await ProxyOwnershipStore.shared.markUserOwned(key);
      expect(proxyDisplaysInMine(saved, key, matchesCatalog: true), isFalse);
      expect(catalogEntryDisplaysInCatalog(saved, key), isTrue);
      expect(proxyDisplaysInMine(saved, key), isTrue);
    },
  );

  test('unclassified catalog record is never exposed as a user proxy', () {
    final key = proxy().pingIdentity;
    const ownership = ProxyOwnershipSnapshot();
    expect(proxyDisplaysInMine(ownership, key, matchesCatalog: true), isFalse);
    expect(catalogEntryDisplaysInCatalog(ownership, key), isTrue);
  });

  test(
    'four catalog entries stay four when one was saved on this device',
    () async {
      final catalog = <ProxyConfig>[
        for (var i = 0; i < 4; i++)
          proxy(server: 'catalog-$i.example', secret: 'secret-$i'),
      ];
      final ownership = await ProxyOwnershipStore.shared.markUserOwned(
        catalog.first.pingIdentity,
      );
      final catalogKeys = {for (final item in catalog) item.pingIdentity};

      final visibleCatalog = catalog
          .where(
            (item) =>
                catalogEntryDisplaysInCatalog(ownership, item.pingIdentity),
          )
          .toList();
      final visibleMine = catalog
          .where(
            (item) => proxyDisplaysInMine(
              ownership,
              item.pingIdentity,
              matchesCatalog: catalogKeys.contains(item.pingIdentity),
            ),
          )
          .toList();

      expect(visibleCatalog, hasLength(4));
      expect(visibleMine, isEmpty);
    },
  );

  test('catalog-bound TD record is not appended as a synthetic row', () {
    expect(
      catalogManagedRecordIsRepresented(
        identity: 'actual-identity',
        proxyId: 42,
        representedIdentities: {'requested-identity', 'actual-identity'},
        representedProxyIds: {42},
      ),
      isTrue,
    );
    expect(
      catalogManagedRecordIsRepresented(
        identity: 'different-identity',
        proxyId: 99,
        representedIdentities: {'actual-identity'},
        representedProxyIds: {42},
      ),
      isFalse,
    );
  });

  test(
    'TDLib-normalized catalog identity is adopted from user records',
    () async {
      final requested = proxy(secret: 'AABB').pingIdentity;
      final returned = proxy(secret: 'normalized-value').pingIdentity;
      await ProxyOwnershipStore.shared.markCatalogManaged(requested);
      await ProxyOwnershipStore.shared.markUserOwned(returned);

      final snapshot = await ProxyOwnershipStore.shared.adoptCatalogManaged({
        requested,
        returned,
      });

      expect(snapshot.catalogManaged, containsAll([requested, returned]));
      expect(snapshot.userOwned, isNot(contains(returned)));
      expect(proxyDisplaysInMine(snapshot, returned), isFalse);
      expect(ProxyOwnershipDiagnostics.actualIdentityAdopted, 1);
    },
  );

  test('first migration classifies exact catalog matches only once', () async {
    final catalogProxy = proxy();
    final differentCredential = proxy(secret: 'ccdd');
    final snapshot = await ProxyOwnershipStore.shared.migrateCatalogMatches(
      proxies: [catalogProxy.tdProxy, differentCredential.tdProxy],
      catalog: [ProxyCatalogEntry(config: catalogProxy)],
    );
    expect(snapshot.migrationComplete, isTrue);
    expect(snapshot.catalogManaged, contains(catalogProxy.pingIdentity));
    expect(
      snapshot.catalogManaged,
      isNot(contains(differentCredential.pingIdentity)),
    );
  });

  test(
    'editing a user proxy migrates ownership without retaining old key',
    () async {
      final oldKey = proxy(server: 'old.example').pingIdentity;
      final newKey = proxy(server: 'new.example').pingIdentity;
      await ProxyOwnershipStore.shared.markUserOwned(oldKey);
      final snapshot = await ProxyOwnershipStore.shared.replaceUserIdentity(
        oldKey,
        newKey,
      );
      expect(snapshot.userOwned, isNot(contains(oldKey)));
      expect(snapshot.userOwned, contains(newKey));
    },
  );

  test('cleanup removes inactive managed records and never user records', () {
    final current = proxy(server: 'current.example');
    final stale = proxy(server: 'stale.example');
    final user = proxy(server: 'user.example');
    Map<String, dynamic> td(
      ProxyConfig config,
      int id, {
      bool enabled = false,
    }) => {...config.tdProxy, 'id': id, 'is_enabled': enabled};

    final plan = planManagedProxyCleanup(
      proxies: [td(current, 1, enabled: true), td(stale, 2), td(user, 3)],
      managedIdentities: {current.pingIdentity, stale.pingIdentity},
      keepIdentity: current.pingIdentity,
    );
    expect(plan.proxyIdsToRemove, [2]);
    expect(plan.survivingIdentities, {current.pingIdentity});
  });

  test(
    'proxy UI and auto switch use ownership rather than endpoint guessing',
    () {
      final view = File('lib/settings/proxy_view.dart').readAsStringSync();
      final auto = File(
        'lib/settings/proxy_auto_switch.dart',
      ).readAsStringSync();
      expect(view, contains('ProxyOwnership.catalogManaged'));
      expect(view, isNot(contains('proxySaveToMine')));
      expect(view, isNot(contains('_saveCatalogProxy')));
      expect(view, contains('markCatalogManaged'));
      expect(view, contains('applyCatalogProxyConfig'));
      expect(view, contains('adoptCatalogManaged'));
      expect(view, contains('representedProxyIds'));
      expect(view, contains('excludedProxyIds'));
      expect(view, isNot(contains('_connectionSummaryRow')));
      final enableRemote = view.substring(
        view.indexOf('Future<void> _enableRemote'),
        view.indexOf('Future<void> _disable'),
      );
      expect(
        enableRemote.indexOf('markCatalogManaged'),
        lessThan(enableRemote.indexOf('applyCatalogProxyConfig')),
      );
      expect(view, contains('cleanupInactive'));
      expect(auto, contains('ProxyOwnership.catalogManaged'));
      expect(auto, contains('applyCatalogProxyConfig'));
      expect(
        auto.indexOf('markCatalogManaged'),
        lessThan(auto.indexOf('await _client.applyCatalogProxyConfig(')),
      );
      expect(auto, contains('cleanupInactive'));
    },
  );
}
