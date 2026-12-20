//
//  proxy_view.dart
//
//  代理 — connection proxy settings backed by TDLib (getProxies / addProxy /
//  enableProxy / disableProxy / removeProxy). A "不使用代理" row plus the list of
//  configured proxies (left radio selection; tap row to enable), and an 添加代理
//  row that opens a full-page custom editor. SOCKS5 / HTTP / MTProto.
//

import 'package:navo/components/section_label.dart';
import 'package:navo/components/page_layout.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:navo/app/navo_router.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/theme/glass_surface_style.dart';

import '../chat/link_handler.dart';
import '../components/app_icons.dart';
import '../components/confirm_dialog.dart';
import '../components/desktop.dart';
import '../components/navo_glass_components.dart';
import '../components/presentation_change_set.dart';
import '../components/share_text.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../tdlib/connection_status.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import 'proxy_auto_switch.dart';
import 'proxy_catalog.dart';
import 'proxy_config.dart';
import 'proxy_ownership_store.dart';
import 'proxy_ping.dart';
import 'proxy_ping_coordinator.dart';
import 'proxy_share.dart';
import 'web_proxy/web_proxy_address.dart';
import 'web_proxy/web_proxy_store.dart';
import 'web_proxy/web_proxy_transport.dart';

class ProxyView extends StatefulWidget {
  const ProxyView({
    super.key,
    this.allowOfflineSave = false,
    this.guideFromLogin = false,
    this.showBackButton = true,
    this.changeTracker,
  });

  /// When true, the add-proxy editor can persist without a ready TDLib session
  /// (used from the login screen).
  final bool allowOfflineSave;

  /// When true, show a short login-failure hint above the list.
  final bool guideFromLogin;

  /// Hide when opened in desktop split detail (sidebar stays visible).
  final bool showBackButton;
  final PresentationChangeTracker<Object>? changeTracker;

  @override
  State<ProxyView> createState() => _ProxyViewState();
}

enum _PingUiState { idle, pinging, ok, timeout, unavailable, failed }

class _ProxyListItem {
  /// Built-in / catalog row. [proxy] is set when TDLib already has a match.
  _ProxyListItem.catalog(ProxyCatalogEntry this.entry, {this.proxy})
    : location = entry.location,
      isCatalog = true;

  /// User-added proxy (not in the remote catalog).
  const _ProxyListItem.user(this.proxy)
    : entry = null,
      location = '',
      isCatalog = false;

  final Map<String, dynamic>? proxy;
  final ProxyCatalogEntry? entry;
  final String location;
  final bool isCatalog;

  String get catalogKey {
    final config = entry?.config;
    if (config == null) return '';
    return config.pingIdentity;
  }

  bool get isSelected => proxy?.boolean('is_enabled') ?? false;
}

class _ProxyViewState extends State<ProxyView> {
  final TdClient _client = TdClient.shared;
  List<Map<String, dynamic>> _proxies = [];
  List<ProxyCatalogEntry> _catalog = [];
  bool _loading = true;
  bool _catalogLoading = true;
  bool _catalogFailed = false;
  bool _autoSwitch = false;
  bool _pingingAll = false;
  ProxyPingBatch? _pingBatch;
  bool _pingAgain = false;
  bool _pingForceAgain = false;
  int _pingGeneration = 0;
  final Map<String, _PingUiState> _pingState = {};
  final Map<String, int> _pingMs = {};
  final Map<String, ProxyPingSnapshot> _pingSnapshots = {};
  List<String> _catalogOrder = const [];
  List<String> _userOrder = const [];
  String? _enablingKey;
  ProxyOwnershipSnapshot _ownership = const ProxyOwnershipSnapshot();

  @override
  void initState() {
    super.initState();
    WebProxyTransport.shared.state.addListener(_webStateChanged);
    unawaited(_bootstrap());
  }

  @override
  void dispose() {
    _pingBatch?.cancel();
    WebProxyTransport.shared.state.removeListener(_webStateChanged);
    super.dispose();
  }

  void _webStateChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _bootstrap() async {
    await ProxyAutoSwitch.shared.ensureStarted();
    final auto = await ProxyConfig.loadAutoSwitch();
    final ownership = await ProxyOwnershipStore.shared.load();
    if (mounted) {
      setState(() {
        _autoSwitch = auto;
        _ownership = ownership;
      });
    }
    final firstMigration = !ownership.migrationComplete;
    final localLoad = _load(reveal: !firstMigration);
    // Normal entry uses the shared memory/persisted TTL cache. Only the user's
    // refresh action bypasses it, so opening this page never becomes a network
    // polling mechanism.
    final catalogLoad = _loadCatalog();
    // Local rows and their cached measurements should become useful without
    // waiting for a remote catalog race to finish.
    await localLoad;
    if (mounted && !firstMigration) unawaited(_pingAll());
    await catalogLoad;
    if (firstMigration) {
      final migrated = await ProxyOwnershipStore.shared.migrateCatalogMatches(
        proxies: _proxies,
        catalog: _catalog,
      );
      if (mounted) {
        setState(() {
          _ownership = migrated;
        });
      }
    }
    await _reconcileManagedRecords(reveal: firstMigration);
    if (mounted) unawaited(_pingAll());
    // This joins the local batch, then measures only newly arrived catalog
    // rows because recent local results hit the coordinator cache.
  }

  Future<void> _loadCatalog({bool force = false}) async {
    if (mounted) {
      setState(() {
        _catalogLoading = true;
        _catalogFailed = false;
      });
    }
    final entries = await ProxyCatalog.fetch(force: force);
    if (!mounted) return;
    setState(() {
      _catalog = entries;
      _catalogLoading = false;
      _catalogFailed = entries.isEmpty;
    });
    if (!_loading && !_ownership.migrationComplete && entries.isNotEmpty) {
      final migrated = await ProxyOwnershipStore.shared.migrateCatalogMatches(
        proxies: _proxies,
        catalog: entries,
      );
      if (mounted) setState(() => _ownership = migrated);
    }
  }

  Future<void> _load({bool ping = false, bool reveal = true}) async {
    try {
      final ownershipFuture = ProxyOwnershipStore.shared.load();
      final webRecords = await WebProxyStore.load();
      final selected = _client.desiredProxy ?? await ProxyConfig.load();
      Map<String, dynamic> res;
      try {
        res = _client.requestClientId == 0
            ? {'proxies': <Map<String, dynamic>>[]}
            : await _client.query({'@type': 'getProxies'});
      } catch (_) {
        res = {'proxies': <Map<String, dynamic>>[]};
      }
      final ownership = await ownershipFuture;
      final list = <Map<String, dynamic>>[
        for (final proxy
            in res.objects('proxies') ?? const <Map<String, dynamic>>[])
          if (!WebProxyStore.isRuntimeRecord(proxy)) proxy,
        for (final proxy in webRecords)
          {
            ...proxy,
            'is_enabled':
                selected.enabled &&
                selected.isWebProxy &&
                selected.pingIdentity ==
                    ProxyConfig.fromTdProxy(proxy).pingIdentity,
          },
      ];
      if (selected.enabled &&
          selected.isWebProxy &&
          !webRecords.any(
            (p) =>
                ProxyConfig.fromTdProxy(p).pingIdentity ==
                selected.pingIdentity,
          )) {
        list.add({
          '@type': 'addedProxy',
          'id': -1073741824,
          'is_enabled': true,
          'proxy': selected.tdProxy,
        });
      }
      if (mounted) {
        setState(() {
          _proxies = list;
          _ownership = ownership;
          if (reveal) _loading = false;
          final keys = {
            for (final proxy in list)
              ProxyConfig.fromTdProxy(proxy).pingIdentity,
          };
          final catalogKeys = {
            for (final entry in _catalog) entry.config.pingIdentity,
          };
          _pingState.removeWhere(
            (key, _) => !keys.contains(key) && !catalogKeys.contains(key),
          );
          _pingMs.removeWhere(
            (key, _) => !keys.contains(key) && !catalogKeys.contains(key),
          );
          _pingSnapshots.removeWhere(
            (key, _) => !keys.contains(key) && !catalogKeys.contains(key),
          );
        });
      }
      if (ping) unawaited(_pingAll());
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<_ProxyListItem> get _catalogItems {
    final items = <_ProxyListItem>[];
    final catalogKeys = <String>{};
    final representedProxyIds = <int>{};
    for (final entry in _catalog) {
      final key = entry.config.pingIdentity;
      final proxy = _tdProxyMatching(
        entry,
        excludedProxyIds: representedProxyIds,
      );
      if (!catalogEntryDisplaysInCatalog(_ownership, key)) {
        continue;
      }
      catalogKeys.add(key);
      if (proxy != null) {
        catalogKeys.add(ProxyConfig.fromTdProxy(proxy).pingIdentity);
        final proxyId = proxy.integer('id');
        if (proxyId != null) representedProxyIds.add(proxyId);
      }
      items.add(_ProxyListItem.catalog(entry, proxy: proxy));
    }
    for (final proxy in _proxies) {
      final config = ProxyConfig.fromTdProxy(proxy);
      final key = config.pingIdentity;
      final proxyId = proxy.integer('id');
      if (_ownership.ownershipOf(key) != ProxyOwnership.catalogManaged ||
          catalogManagedRecordIsRepresented(
            identity: key,
            proxyId: proxyId,
            representedIdentities: catalogKeys,
            representedProxyIds: representedProxyIds,
          )) {
        continue;
      }
      items.add(
        _ProxyListItem.catalog(
          ProxyCatalogEntry(config: config.copy(enabled: false)),
          proxy: proxy,
        ),
      );
    }
    return _orderedItems(items, _catalogOrder);
  }

  List<_ProxyListItem> get _userItems {
    final catalogKeys = {
      for (final entry in _catalog) entry.config.pingIdentity,
    };
    final items = [
      for (final proxy in _proxies)
        if (proxyDisplaysInMine(
          _ownership,
          ProxyConfig.fromTdProxy(proxy).pingIdentity,
          matchesCatalog: catalogKeys.contains(
            ProxyConfig.fromTdProxy(proxy).pingIdentity,
          ),
        ))
          _ProxyListItem.user(proxy),
    ];
    return _orderedItems(items, _userOrder);
  }

  Map<String, dynamic>? _tdProxyMatching(
    ProxyCatalogEntry entry, {
    Set<int> excludedProxyIds = const <int>{},
  }) {
    for (final proxy in _proxies) {
      final proxyId = proxy.integer('id');
      if (proxyId != null && excludedProxyIds.contains(proxyId)) continue;
      if (entry.config.matchesTdProxy(proxy)) return proxy;
    }
    // TDLib can normalize the MTProto secret it returns. Once that returned
    // identity is app-managed, endpoint fallback is safe and keeps selection
    // on the original catalog row instead of rendering a second user row.
    for (final proxy in _proxies) {
      final proxyId = proxy.integer('id');
      if (proxyId != null && excludedProxyIds.contains(proxyId)) continue;
      final identity = ProxyConfig.fromTdProxy(proxy).pingIdentity;
      if (_ownership.ownershipOf(identity) == ProxyOwnership.catalogManaged &&
          entry.config.matchesTdEndpoint(proxy)) {
        return proxy;
      }
    }
    return null;
  }

  List<_ProxyListItem> get _allPingItems => [
    for (final item in [..._catalogItems, ..._userItems])
      if (!(item.entry?.config ?? ProxyConfig.fromTdProxy(item.proxy!))
              .isWebProxy ||
          item.isSelected)
        item,
  ];

  List<_ProxyListItem> _orderedItems(
    List<_ProxyListItem> items,
    List<String> order,
  ) {
    if (order.isEmpty) return items;
    final positions = <String, int>{
      for (var i = 0; i < order.length; i++) order[i]: i,
    };
    items.sort(
      (a, b) => (positions[_itemKey(a)] ?? 1 << 30).compareTo(
        positions[_itemKey(b)] ?? 1 << 30,
      ),
    );
    return items;
  }

  String _itemKey(_ProxyListItem item) =>
      item.entry?.config.pingIdentity ??
      ProxyConfig.fromTdProxy(item.proxy!).pingIdentity;

  Future<void> _pingAll({bool force = false}) async {
    final active = _pingBatch;
    if (active != null) {
      _pingAgain = true;
      _pingForceAgain = _pingForceAgain || force;
      await active.done;
      return;
    }
    final items = _allPingItems;
    if (items.isEmpty) return;
    final clientId = _client.requestClientId;
    if (clientId == 0) {
      setState(() {
        for (final item in items) {
          _pingState[_itemKey(item)] = _PingUiState.unavailable;
        }
      });
      return;
    }
    final generation = ++_pingGeneration;
    final accountSlot = _client.activeSlot;
    final recoveryGeneration = _client.recoveryGeneration;
    final pathGeneration = ConnectionStatus.shared.pathGeneration;
    final targets = <ProxyPingTarget>[
      for (var i = 0; i < items.length; i++)
        ProxyPingTarget(
          config:
              items[i].entry?.config ??
              ProxyConfig.fromTdProxy(items[i].proxy!),
          source: items[i].isCatalog
              ? ProxyPingTargetSource.catalog
              : ProxyPingTargetSource.user,
          tdProxyId: items[i].proxy?.integer('id'),
          originalIndex: i,
        ),
    ];
    setState(() {
      _pingingAll = true;
      for (final target in targets) {
        final cached = force
            ? null
            : ProxyPingCoordinator.shared.cached(
                target,
                clientId: clientId,
                recoveryGeneration: recoveryGeneration,
                pathGeneration: pathGeneration,
              );
        if (cached != null) {
          _applyPingSnapshot(cached);
        } else {
          _pingState[target.key] = _PingUiState.pinging;
        }
      }
    });
    late final ProxyPingBatch batch;
    batch = ProxyPingCoordinator.shared.startBatch(
      targets,
      clientId: clientId,
      recoveryGeneration: recoveryGeneration,
      pathGeneration: pathGeneration,
      force: force,
      isCurrent: () =>
          mounted &&
          generation == _pingGeneration &&
          _client.isClientActiveForSlot(accountSlot, clientId),
      onUpdate: (update) {
        if (!mounted || generation != _pingGeneration) return;
        setState(() {
          _applyPingSnapshot(update.snapshot);
        });
      },
    );
    _pingBatch = batch;
    await batch.done;
    if (!mounted ||
        generation != _pingGeneration ||
        !_client.isClientActiveForSlot(accountSlot, clientId)) {
      if (identical(_pingBatch, batch)) _pingBatch = null;
      return;
    }
    setState(() {
      _pingingAll = false;
      _applyStableSort();
      if (identical(_pingBatch, batch)) _pingBatch = null;
    });
    if (_pingAgain) {
      final rerunForce = _pingForceAgain;
      _pingAgain = false;
      _pingForceAgain = false;
      unawaited(_pingAll(force: rerunForce));
    }
  }

  void _applyPingSnapshot(ProxyPingSnapshot snapshot) {
    final key = snapshot.target.key;
    _pingSnapshots[key] = snapshot;
    final result = snapshot.result;
    if (result.ok) {
      _pingState[key] = _PingUiState.ok;
      _pingMs[key] = result.milliseconds;
      return;
    }
    _pingMs.remove(key);
    _pingState[key] = switch (result.failure) {
      ProxyPingFailure.timeout => _PingUiState.timeout,
      ProxyPingFailure.networkUnavailable => _PingUiState.unavailable,
      _ => _PingUiState.failed,
    };
  }

  void _applyStableSort() {
    String? selected;
    for (final proxy in _proxies) {
      if (proxy.boolean('is_enabled') ?? false) {
        selected = ProxyConfig.fromTdProxy(proxy).pingIdentity;
        break;
      }
    }
    final catalogTargets = [
      for (var i = 0; i < _catalog.length; i++)
        ProxyPingTarget(
          config: _catalog[i].config,
          source: ProxyPingTargetSource.catalog,
          originalIndex: i,
        ),
    ];
    final userTargets = <ProxyPingTarget>[];
    for (var i = 0; i < _proxies.length; i++) {
      final proxy = _proxies[i];
      final config = ProxyConfig.fromTdProxy(proxy);
      if (_ownership.ownershipOf(config.pingIdentity) ==
          ProxyOwnership.catalogManaged) {
        continue;
      }
      userTargets.add(
        ProxyPingTarget(
          config: config,
          source: ProxyPingTargetSource.user,
          tdProxyId: proxy.integer('id'),
          originalIndex: i,
        ),
      );
    }
    _catalogOrder = [
      for (final target in sortProxyPingTargets(
        catalogTargets,
        _pingSnapshots,
        selectedKey: selected,
      ))
        target.key,
    ];
    _userOrder = [
      for (final target in sortProxyPingTargets(
        userTargets,
        _pingSnapshots,
        selectedKey: selected,
      ))
        target.key,
    ];
  }

  bool get _anyEnabled => _proxies.any((p) => p.boolean('is_enabled') ?? false);

  Future<void> _setAutoSwitch(bool value) async {
    setState(() => _autoSwitch = value);
    await ProxyAutoSwitch.shared.setEnabled(value);
    widget.changeTracker?.markAffected('proxy-auto-switch');
    // selectFastest already pings when turning on — don't re-ping the list.
    unawaited(_load());
  }

  Future<void> _enable(Map<String, dynamic> proxy) async {
    final config = ProxyConfig.fromTdProxy(proxy);
    final key = config.pingIdentity;
    if ((proxy.boolean('is_enabled') ?? false) || _enablingKey != null) return;
    final slot = _client.activeSlot;
    final clientId = _client.requestClientId;
    final recoveryGeneration = _client.recoveryGeneration;
    ProxyAutoSwitch.shared.markManualSelection();
    setState(() => _enablingKey = key);
    try {
      await _client.applyProxyConfig(config.copy(enabled: true));
      if (!_proxyTransactionCurrent(slot, clientId, recoveryGeneration)) return;
      _ownership = await ProxyOwnershipStore.shared.markUserOwned(key);
      await ProxyConfig.save(config.copy(enabled: true));
      widget.changeTracker?.markAffected('proxy-config');
      await _cleanupManaged(keepIdentity: key);
      await _load();
    } catch (_) {
      if (mounted) {
        showToast(context, AppStrings.t(AppStringKeys.proxyEnableFailed));
      }
    } finally {
      if (mounted && _enablingKey == key) {
        setState(() => _enablingKey = null);
      }
    }
  }

  Future<void> _enableRemote(ProxyCatalogEntry entry) async {
    if (entry.config.isWebProxy) {
      if (_enablingKey != null) return;
      final config = entry.config.copy(enabled: true);
      setState(() => _enablingKey = config.pingIdentity);
      ProxyAutoSwitch.shared.markManualSelection();
      try {
        if (_client.requestClientId != 0) {
          await _client.applyProxyConfig(config);
        }
        await ProxyConfig.save(config);
        await ProxyOwnershipStore.shared.markCatalogManaged(
          config.pingIdentity,
        );
        widget.changeTracker?.markAffected('proxy-config');
        await _load();
      } catch (_) {
        if (mounted) showToast(context, AppStringKeys.proxyEnableFailed);
      } finally {
        if (mounted) setState(() => _enablingKey = null);
      }
      return;
    }
    final key = entry.config.pingIdentity;
    if (_enablingKey != null) return;
    final existing = _tdProxyMatching(entry);
    final config = entry.config.copy(enabled: true);
    final slot = _client.activeSlot;
    final clientId = _client.requestClientId;
    final recoveryGeneration = _client.recoveryGeneration;
    ProxyAutoSwitch.shared.markManualSelection();
    setState(() => _enablingKey = key);
    final ownershipBefore = _ownership.ownershipOf(key);
    var ownershipReserved = false;
    var keepReservation = false;
    try {
      final reserved = await ProxyOwnershipStore.shared.markCatalogManaged(
        key,
        reusedExisting: existing != null,
      );
      ownershipReserved =
          ownershipBefore == null &&
          reserved.ownershipOf(key) == ProxyOwnership.catalogManaged;
      if (!_proxyTransactionCurrent(
        slot,
        clientId,
        recoveryGeneration,
        allowUnavailable: widget.allowOfflineSave,
      )) {
        if (ownershipReserved) {
          _ownership = await ProxyOwnershipStore.shared.forget(key);
        }
        return;
      }
      setState(() => _ownership = reserved);

      var applied = false;
      if (clientId != 0) {
        final report = await _client.applyCatalogProxyConfig(config);
        final returnedIdentities = <String>{key};
        for (final record in report.records) {
          final identity = record.identity;
          if (identity != null && (record.created || record.enabled)) {
            returnedIdentities.add(identity);
          }
        }
        _ownership = await ProxyOwnershipStore.shared.adoptCatalogManaged(
          returnedIdentities,
        );
        keepReservation = report.records.any(
          (record) => record.created || record.enabled,
        );
        applied = report.forClient(clientId)?.enabled ?? false;
        if (!applied && !widget.allowOfflineSave) {
          throw StateError('Active TDLib client did not enable proxy');
        }
      }
      if (!applied && widget.allowOfflineSave) {
        await ProxyConfig.save(config);
        keepReservation = true;
      }
      if (!_proxyTransactionCurrent(
        slot,
        clientId,
        recoveryGeneration,
        allowUnavailable: widget.allowOfflineSave,
      )) {
        return;
      }
      if (applied) await ProxyConfig.save(config);
      widget.changeTracker?.markAffected('proxy-config');
      if (applied) await _cleanupManaged(keepIdentity: key);
    } catch (error) {
      if (ownershipReserved && !keepReservation) {
        final restored = await ProxyOwnershipStore.shared.forget(key);
        if (mounted) setState(() => _ownership = restored);
      }
      debugPrint('🌐 [Navo] enable remote proxy failed: ${error.runtimeType}');
      if (mounted) {
        showToast(context, AppStrings.t(AppStringKeys.proxyEnableFailed));
      }
      return;
    } finally {
      if (mounted && _enablingKey == key) {
        setState(() => _enablingKey = null);
      }
    }
    await _load();
  }

  Future<void> _disable() async {
    if (!_anyEnabled || _enablingKey != null) return;
    const key = 'direct';
    final slot = _client.activeSlot;
    final clientId = _client.requestClientId;
    final recoveryGeneration = _client.recoveryGeneration;
    ProxyAutoSwitch.shared.markManualSelection();
    setState(() => _enablingKey = key);
    try {
      final direct = (await ProxyConfig.load()).copy(enabled: false);
      await _client.applyProxyConfig(direct);
      if (!_proxyTransactionCurrent(slot, clientId, recoveryGeneration)) return;
      await ProxyConfig.disable();
      widget.changeTracker?.markAffected('proxy-config');
      await _cleanupManaged();
      await _load();
    } catch (_) {
      if (mounted) {
        showToast(context, AppStrings.t(AppStringKeys.proxyEnableFailed));
      }
    } finally {
      if (mounted && _enablingKey == key) {
        setState(() => _enablingKey = null);
      }
    }
  }

  bool _proxyTransactionCurrent(
    int slot,
    int clientId,
    int recoveryGeneration, {
    bool allowUnavailable = false,
  }) =>
      mounted &&
      recoveryGeneration == _client.recoveryGeneration &&
      ((allowUnavailable && clientId == 0) ||
          (clientId != 0 && _client.isClientActiveForSlot(slot, clientId)));

  Future<void> _cleanupManaged({String? keepIdentity}) async {
    final snapshot = await ProxyOwnershipStore.shared.cleanupInactive(
      _client,
      keepIdentity: keepIdentity,
      recoveryGeneration: _client.recoveryGeneration,
    );
    if (mounted) setState(() => _ownership = snapshot);
  }

  Future<void> _reconcileManagedRecords({bool reveal = false}) async {
    String? keepIdentity;
    for (final proxy in _proxies) {
      if (!(proxy.boolean('is_enabled') ?? false)) continue;
      final key = ProxyConfig.fromTdProxy(proxy).pingIdentity;
      if (_ownership.ownershipOf(key) == ProxyOwnership.catalogManaged) {
        keepIdentity = key;
      }
      break;
    }
    final recoveryGeneration = _client.recoveryGeneration;
    final snapshot = await ProxyOwnershipStore.shared.cleanupInactive(
      _client,
      keepIdentity: keepIdentity,
      recoveryGeneration: recoveryGeneration,
    );
    if (!mounted || recoveryGeneration != _client.recoveryGeneration) return;
    setState(() => _ownership = snapshot);
    await _load(reveal: reveal);
  }

  Future<void> _pingOne(Map<String, dynamic> proxy) async {
    final id = proxy.integer('id') ?? 0;
    if (id == 0) return;
    await _pingTarget(
      ProxyPingTarget(
        config: ProxyConfig.fromTdProxy(proxy),
        source: ProxyPingTargetSource.user,
        tdProxyId: id,
      ),
    );
  }

  Future<void> _pingRemote(ProxyCatalogEntry entry) async {
    await _pingTarget(
      ProxyPingTarget(
        config: entry.config,
        source: ProxyPingTargetSource.catalog,
      ),
    );
  }

  Future<void> _pingTarget(ProxyPingTarget target) async {
    final key = target.key;
    if (_pingState[key] == _PingUiState.pinging) return;
    final clientId = _client.requestClientId;
    final slot = _client.activeSlot;
    final recoveryGeneration = _client.recoveryGeneration;
    final pathGeneration = ConnectionStatus.shared.pathGeneration;
    if (clientId == 0) {
      setState(() => _pingState[key] = _PingUiState.unavailable);
      return;
    }
    setState(() => _pingState[key] = _PingUiState.pinging);
    final snapshot = await ProxyPingCoordinator.shared.measure(
      target,
      clientId: clientId,
      recoveryGeneration: recoveryGeneration,
      pathGeneration: pathGeneration,
      force: true,
      priority: true,
    );
    if (!mounted || !_client.isClientActiveForSlot(slot, clientId)) return;
    setState(() => _applyPingSnapshot(snapshot));
  }

  Future<void> _remove(int id) async {
    final ok = await confirmDialog(
      context,
      title: AppStrings.t(AppStringKeys.proxyDeleteProxy),
      confirmText: AppStrings.t(AppStringKeys.chatDelete),
      destructive: true,
    );
    if (!ok) return;
    final removed = _proxies.firstWhere(
      (proxy) => proxy.integer('id') == id,
      orElse: () => const <String, dynamic>{},
    );
    final wasEnabled = removed.boolean('is_enabled') ?? false;
    if (id < 0) {
      try {
        if (wasEnabled) {
          final disabled = (await ProxyConfig.load()).copy(enabled: false);
          if (_client.requestClientId != 0) {
            await _client.applyProxyConfig(disabled);
          }
          await ProxyConfig.save(disabled);
        }
        await WebProxyStore.remove(id);
        await ProxyOwnershipStore.shared.forget(
          ProxyConfig.fromTdProxy(removed).pingIdentity,
        );
        widget.changeTracker?.record(PresentationMutationKind.removed, id);
        await _load();
      } catch (_) {
        if (mounted) showToast(context, AppStringKeys.proxyEditFailed);
      }
      return;
    }
    var removedSuccessfully = false;
    try {
      await _client.query({'@type': 'removeProxy', 'proxy_id': id});
      // Keep other account slots in sync without conflating credentials that
      // happen to share one endpoint.
      if (removed.isNotEmpty) {
        unawaited(
          TdClient.shared.removeMatchingProxyFromAllSlots(
            ProxyConfig.fromTdProxy(removed).copy(enabled: false),
          ),
        );
      }
      if (wasEnabled) {
        await ProxyConfig.disable();
        unawaited(_client.applySavedProxyToAllSlots());
      }
      widget.changeTracker?.record(PresentationMutationKind.removed, id);
      removedSuccessfully = true;
    } catch (_) {
      if (mounted) {
        showToast(context, AppStrings.t(AppStringKeys.proxyEditFailed));
      }
    }
    if (removedSuccessfully && removed.isNotEmpty) {
      final key = ProxyConfig.fromTdProxy(removed).pingIdentity;
      _ownership = await ProxyOwnershipStore.shared.forget(key);
      _pingState.remove(key);
      _pingMs.remove(key);
    }
    unawaited(_load());
  }

  Future<void> _add() async {
    final added = await NavoRouter.pushPage<bool>(
      context,
      ProxyEditView(allowOfflineSave: widget.allowOfflineSave),
    );
    if (added == true) {
      widget.changeTracker?.record(
        PresentationMutationKind.created,
        'proxy',
        requiresReconcile: true,
      );
      unawaited(_load());
    }
  }

  Future<void> _edit(Map<String, dynamic> proxy) async {
    final id = proxy.integer('id') ?? 0;
    if (id == 0) return;
    final enabled = proxy.boolean('is_enabled') ?? false;
    final edited = await NavoRouter.pushPage<bool>(
      context,
      ProxyEditView(
        allowOfflineSave: widget.allowOfflineSave,
        proxyId: id,
        initial: ProxyConfig.fromTdProxy(proxy),
        keepEnabled: enabled,
      ),
    );
    if (edited == true) {
      widget.changeTracker?.record(
        PresentationMutationKind.updated,
        id,
        requiresReconcile: true,
      );
      unawaited(_load());
    }
  }

  Widget _shareButton(ProxyConfig config) {
    return Builder(
      builder: (buttonContext) => NavoGlassIconButton.compact(
        tooltip: AppStrings.t(AppStringKeys.topicChatShare),
        semanticLabel: AppStrings.t(AppStringKeys.topicChatShare),
        onPressed: () {
          final box = buttonContext.findRenderObject() as RenderBox?;
          final origin = box != null && box.hasSize
              ? box.localToGlobal(Offset.zero) & box.size
              : null;
          unawaited(
            shareTextLink(
              buttonContext,
              proxyShareText(
                config,
                labels: (
                  server: AppStrings.t(AppStringKeys.proxyServer),
                  port: AppStrings.t(AppStringKeys.proxyPort),
                  username: AppStrings.t(AppStringKeys.editProfileUsername),
                  password: AppStrings.t(AppStringKeys.proxyPassword),
                ),
              ),
              sharePositionOrigin: origin,
            ),
          );
        },
        icon: AppIcon(
          HeroAppIcons.share,
          size: 18,
          color: context.colors.textSecondary,
        ),
      ),
    );
  }

  static String _typeLabel(Map<String, dynamic> proxy) {
    final details = ProxyConfig.tdProxyDetails(proxy);
    return switch (details.obj('type')?.type) {
      'proxyTypeWeb' => 'WEB',
      'proxyTypeSocks5' => 'SOCKS5',
      'proxyTypeHttp' => 'HTTP',
      'proxyTypeMtproto' => 'MTProto',
      _ => AppStrings.t(AppStringKeys.proxyTitle),
    };
  }

  String _pingLabel(String key) {
    if (WebProxyTransport.shared.identity == key) {
      switch (WebProxyTransport.shared.state.value) {
        case WebProxyState.connecting:
          return AppStrings.t(AppStringKeys.connectionConnectingToProxy);
        case WebProxyState.reconnecting:
          return AppStrings.t(AppStringKeys.connectionConnecting);
        case WebProxyState.unavailable:
          return AppStrings.t(AppStringKeys.proxyNetworkUnavailable);
        default:
          break;
      }
    }
    return switch (_pingState[key] ?? _PingUiState.idle) {
      _PingUiState.pinging => AppStrings.t(AppStringKeys.proxyPinging),
      _PingUiState.failed => AppStrings.t(AppStringKeys.proxyPingFailed),
      _PingUiState.timeout => AppStrings.t(AppStringKeys.proxyPingTimeout),
      _PingUiState.unavailable => AppStrings.t(
        AppStringKeys.proxyNetworkUnavailable,
      ),
      _PingUiState.ok => AppStrings.t(AppStringKeys.proxyPingMs, {
        'value1': '${_pingMs[key] ?? 0}',
      }),
      _PingUiState.idle => AppStrings.t(AppStringKeys.proxyPingPending),
    };
  }

  Color _pingColorFor(_PingUiState state, AppColors c) {
    return switch (state) {
      _PingUiState.failed || _PingUiState.timeout => c.danger,
      _PingUiState.ok => c.success,
      _ => c.textTertiary,
    };
  }

  String? get _fastestKey {
    String? best;
    var bestMs = 1 << 30;
    for (final entry in _pingMs.entries) {
      if (_pingState[entry.key] != _PingUiState.ok) continue;
      if (entry.value < bestMs) {
        best = entry.key;
        bestMs = entry.value;
      }
    }
    return best;
  }

  Future<void> _refreshAll() async {
    if (_pingingAll || _loading) return;
    if (WebProxyTransport.shared.identity != null &&
        WebProxyTransport.shared.state.value != WebProxyState.ready) {
      await WebProxyTransport.shared.retryNow();
    }
    await _loadCatalog(force: true);
    if (mounted) await _pingAll(force: true);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final catalogItems = _catalogItems;
    final userItems = _userItems;
    final hasAnyProxy = catalogItems.isNotEmpty || userItems.isNotEmpty;
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(
              title: AppStrings.t(AppStringKeys.proxyTitle),
              // Split detail / chat-list pane: force-hide. Stacked push on phone:
              // showBackButton true → imply via maybePop (won't empty a root).
              automaticallyImplyBack: widget.showBackButton,
              onBack: widget.showBackButton
                  ? () => Navigator.of(context).maybePop()
                  : null,
              trailing: Tooltip(
                message: AppStrings.t(AppStringKeys.proxyRefreshPing),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _pingingAll || _loading
                      ? null
                      : () => unawaited(_refreshAll()),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: AppIcon(
                      HeroAppIcons.arrowsRotate,
                      size: 22,
                      color: _pingingAll ? c.textTertiary : c.textPrimary,
                    ),
                  ),
                ),
              ),
            ),
            Expanded(
              child: NavoPageContent(
                child: _loading
                    ? const Center(
                        child: SizedBox(
                          width: 24,
                          height: 24,
                          child: CircularProgressIndicator.adaptive(
                            strokeWidth: 2,
                          ),
                        ),
                      )
                    : ListView(
                        padding: const EdgeInsets.fromLTRB(
                          AppSpacing.xxl,
                          14,
                          AppSpacing.xxl,
                          24,
                        ),
                        children: [
                          if (widget.guideFromLogin) ...[
                            _guideCard(),
                            const SizedBox(height: 14),
                          ],
                          ...[_botPromoCard(), const SizedBox(height: 14)],
                          _card([
                            _autoSwitchRow(),
                            const InsetDivider(leadingInset: 16),
                            _noneRow(),
                          ]),
                          const SizedBox(height: 14),
                          if (!hasAnyProxy && !_catalogLoading)
                            _card([
                              if (_catalogFailed)
                                _catalogFailedRow()
                              else
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    16,
                                    18,
                                    16,
                                    18,
                                  ),
                                  child: Text(
                                    AppStrings.t(AppStringKeys.proxyEmptyList),
                                    textAlign: TextAlign.center,
                                    style: AppTextStyle.callout(
                                      c.textSecondary,
                                    ),
                                  ),
                                ),
                            ])
                          else ...[
                            if (_catalogLoading ||
                                _catalogFailed ||
                                catalogItems.isNotEmpty) ...[
                              _sectionLabel(
                                AppStrings.t(AppStringKeys.proxyCatalogSection),
                              ),
                              AnimatedSwitcher(
                                duration: AppMotion.duration(
                                  context,
                                  AppDuration.fast,
                                ),
                                child: KeyedSubtree(
                                  key: ValueKey<int>(
                                    Object.hashAll(_catalogOrder),
                                  ),
                                  child: _card([
                                    if (_catalogLoading)
                                      Padding(
                                        padding: const EdgeInsets.fromLTRB(
                                          16,
                                          14,
                                          16,
                                          14,
                                        ),
                                        child: Row(
                                          children: [
                                            const SizedBox(
                                              width: 14,
                                              height: 14,
                                              child:
                                                  CircularProgressIndicator.adaptive(
                                                    strokeWidth: 1.6,
                                                  ),
                                            ),
                                            const SizedBox(width: 10),
                                            Expanded(
                                              child: Text(
                                                AppStrings.t(
                                                  AppStringKeys
                                                      .proxyCatalogLoading,
                                                ),
                                                style: AppTextStyle.footnote(
                                                  c.textSecondary,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    if (!_catalogLoading && _catalogFailed)
                                      _catalogFailedRow(),
                                    if ((_catalogLoading || _catalogFailed) &&
                                        catalogItems.isNotEmpty)
                                      const InsetDivider(leadingInset: 16),
                                    for (
                                      var i = 0;
                                      i < catalogItems.length;
                                      i++
                                    ) ...[
                                      if (i > 0)
                                        const InsetDivider(leadingInset: 52),
                                      _catalogProxyRow(catalogItems[i]),
                                    ],
                                  ]),
                                ),
                              ),
                              const SizedBox(height: 14),
                            ],
                            if (userItems.isNotEmpty) ...[
                              _sectionLabel(
                                AppStrings.t(AppStringKeys.proxyMineSection),
                              ),
                              AnimatedSwitcher(
                                duration: AppMotion.duration(
                                  context,
                                  AppDuration.fast,
                                ),
                                child: KeyedSubtree(
                                  key: ValueKey<int>(
                                    Object.hashAll(_userOrder),
                                  ),
                                  child: _card([
                                    for (
                                      var i = 0;
                                      i < userItems.length;
                                      i++
                                    ) ...[
                                      if (i > 0)
                                        const InsetDivider(leadingInset: 52),
                                      _proxyRow(userItems[i].proxy!),
                                    ],
                                  ]),
                                ),
                              ),
                              const SizedBox(height: 14),
                            ],
                          ],
                          _card([_addRow()]),
                          const SizedBox(height: 10),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            child: Text(
                              AppStrings.t(AppStringKeys.proxyDescription),
                              textAlign: TextAlign.center,
                              style: AppTextStyle.caption(
                                c.textTertiary,
                              ).copyWith(height: 1.35),
                            ),
                          ),
                        ],
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sectionLabel(String title) => NavoSectionLabel(
    title: Text(title),
    padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 8),
  );

  Future<void> _retryCatalog() async {
    if (_catalogLoading) return;
    await _loadCatalog(force: true);
  }

  Widget _catalogFailedRow() {
    final c = context.colors;
    return DesktopClickable.row(
      onTap: () => unawaited(_retryCatalog()),
      child: SizedBox(
        height: 52,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Flexible(
                child: Text(
                  AppStrings.t(AppStringKeys.proxyCatalogFailed),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.callout(c.textSecondary),
                ),
              ),
              const SizedBox(width: 10),
              AppIcon(
                HeroAppIcons.arrowsRotate,
                size: 14,
                color: context.colors.action,
              ),
              const SizedBox(width: 4),
              Text(
                AppStrings.t(AppStringKeys.proxyCatalogRetry),
                style: AppTextStyle.callout(
                  context.colors.action,
                  weight: AppTextWeight.semibold,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _guideCard() {
    final c = context.colors;
    return _card([
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Text(
          AppStrings.t(AppStringKeys.proxyGuideFromLogin),
          style: AppTextStyle.callout(c.textPrimary).copyWith(height: 1.35),
        ),
      ),
    ]);
  }

  Widget _card(List<Widget> children) => SettingsCard.rows(children: children);

  Widget _autoSwitchRow() {
    final c = context.colors;
    return SizedBox(
      height: 52,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            Expanded(
              child: Text(
                AppStrings.t(AppStringKeys.proxyAutoSwitch),
                style: AppTextStyle.bodyLarge(c.textPrimary),
              ),
            ),
            NavoGlassSwitch(value: _autoSwitch, onChanged: _setAutoSwitch),
          ],
        ),
      ),
    );
  }

  Widget _selectionDot({required bool selected}) {
    final c = context.colors;
    return Container(
      width: 22,
      height: 22,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: selected ? context.colors.action : c.divider,
          width: selected ? 0 : 1.5,
        ),
        color: selected ? context.colors.action : Colors.transparent,
      ),
      alignment: Alignment.center,
      child: selected
          ? AppIcon(
              HeroAppIcons.check,
              size: 13,
              color: context.colors.onAction,
            )
          : null,
    );
  }

  Widget _noneRow() {
    final c = context.colors;
    final selected = !_anyEnabled;
    return DesktopClickable.row(
      onTap: _disable,
      child: SizedBox(
        height: 52,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              if (_enablingKey == 'direct')
                const SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator.adaptive(strokeWidth: 2),
                )
              else
                _selectionDot(selected: selected),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  AppStrings.t(AppStringKeys.proxyDisabled),
                  style: AppTextStyle.bodyLarge(c.textPrimary),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _proxyRow(Map<String, dynamic> proxy, {String location = ''}) {
    final c = context.colors;
    final details = ProxyConfig.tdProxyDetails(proxy);
    final id = proxy.integer('id') ?? 0;
    final key = ProxyConfig.fromTdProxy(proxy).pingIdentity;
    final enabled = proxy.boolean('is_enabled') ?? false;
    final server = details.str('server') ?? '';
    final port = details.integer('port') ?? 0;
    final pingText = ProxyConfig.fromTdProxy(proxy).isWebProxy && !enabled
        ? ''
        : _pingLabel(key);
    final pingState = _pingState[key] ?? _PingUiState.idle;
    final subtitle = location.isNotEmpty
        ? '$location · ${_typeLabel(proxy)}'
        : _typeLabel(proxy);
    final title = location.isNotEmpty ? location : '$server:$port';
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 420;
        return Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: DesktopRowStyle.borderRadius,
            onTap: () => _enable(proxy),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: NavoActionRow(
                children: [
                  if (_enablingKey == key)
                    const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator.adaptive(strokeWidth: 2),
                    )
                  else
                    _selectionDot(selected: enabled),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyle.bodyLarge(
                            c.textPrimary,
                            weight: AppTextWeight.semibold,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          location.isNotEmpty
                              ? '$server:$port · $subtitle'
                              : subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyle.caption(c.textSecondary),
                        ),
                        if (compact &&
                            (pingText.isNotEmpty ||
                                pingState == _PingUiState.pinging)) ...[
                          const SizedBox(height: 4),
                          _pingBadge(
                            text: pingText,
                            state: pingState,
                            fastest: _fastestKey == key,
                            onTap: () => _pingOne(proxy),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (!compact &&
                      (pingText.isNotEmpty ||
                          pingState == _PingUiState.pinging)) ...[
                    _pingBadge(
                      text: pingText,
                      state: pingState,
                      fastest: _fastestKey == key,
                      onTap: () => _pingOne(proxy),
                    ),
                  ],
                  _shareButton(ProxyConfig.fromTdProxy(proxy)),
                  NavoGlassIconButton.compact(
                    onPressed: () => _edit(proxy),
                    icon: AppIcon(
                      HeroAppIcons.pen,
                      size: 18,
                      color: c.textSecondary,
                    ),
                  ),
                  NavoGlassIconButton.compact(
                    onPressed: () => _remove(id),
                    icon: AppIcon(
                      HeroAppIcons.circleMinus,
                      size: 20,
                      color: context.colors.danger.withValues(alpha: 0.85),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _catalogProxyRow(_ProxyListItem item) {
    final entry = item.entry!;
    final c = context.colors;
    final config = entry.config;
    final key = item.catalogKey;
    final pingText = config.isWebProxy && !item.isSelected
        ? ''
        : _pingLabel(key);
    final pingState = _pingState[key] ?? _PingUiState.idle;
    final title = entry.location.isNotEmpty
        ? entry.location
        : '${config.server}:${config.port}';
    final subtitle = entry.location.isNotEmpty
        ? '${config.server}:${config.port} · ${config.label}'
        : config.label;
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 420;
        return Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: DesktopRowStyle.borderRadius,
            onTap: () => _enableRemote(entry),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 10, 12),
              child: Row(
                children: [
                  if (_enablingKey == key)
                    const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator.adaptive(strokeWidth: 2),
                    )
                  else
                    _selectionDot(selected: item.isSelected),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyle.bodyLarge(
                            c.textPrimary,
                            weight: AppTextWeight.semibold,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyle.caption(c.textSecondary),
                        ),
                        if (compact &&
                            (pingText.isNotEmpty ||
                                pingState == _PingUiState.pinging)) ...[
                          const SizedBox(height: 4),
                          _pingBadge(
                            text: pingText,
                            state: pingState,
                            fastest: _fastestKey == key,
                            onTap: () => _pingRemote(entry),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (!compact &&
                      (pingText.isNotEmpty ||
                          pingState == _PingUiState.pinging)) ...[
                    _pingBadge(
                      text: pingText,
                      state: pingState,
                      fastest: _fastestKey == key,
                      onTap: () => _pingRemote(entry),
                    ),
                  ],
                  _shareButton(config),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _pingBadge({
    required String text,
    required _PingUiState state,
    bool fastest = false,
    required VoidCallback onTap,
  }) {
    final c = context.colors;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.only(right: 8),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: state == _PingUiState.failed || state == _PingUiState.timeout
              ? context.colors.danger.withValues(alpha: 0.12)
              : state == _PingUiState.ok
              ? context.colors.action.withValues(alpha: 0.12)
              : c.groupedBackground,
          borderRadius: BorderRadius.circular(AppRadius.small),
        ),
        child: state == _PingUiState.pinging
            ? SizedBox(
                width: 12,
                height: 12,
                child: CircularProgressIndicator.adaptive(
                  strokeWidth: 1.6,
                  valueColor: AlwaysStoppedAnimation(context.colors.action),
                ),
              )
            : Semantics(
                label: fastest
                    ? AppStrings.t(AppStringKeys.proxyFastest)
                    : null,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (fastest) ...[
                      AppIcon(
                        HeroAppIcons.flash,
                        size: 11,
                        color: _pingColorFor(state, c),
                      ),
                      const SizedBox(width: 3),
                    ],
                    Flexible(
                      child: Text(
                        text,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.caption(
                          _pingColorFor(state, c),
                          weight: AppTextWeight.semibold,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
      ),
    );
  }

  Widget _addRow() {
    return DesktopClickable.row(
      onTap: _add,
      child: SizedBox(
        height: 52,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              AppIcon(
                HeroAppIcons.plus,
                size: 18,
                color: context.colors.action,
              ),
              const SizedBox(width: 10),
              Text(
                AppStrings.t(AppStringKeys.proxyAddProxy),
                style: AppTextStyle.bodyLarge(context.colors.action),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static const _promoBotUsername = 'OneTapLinkBot';
  static const _promoBotHandle = 'navo.social/$_promoBotUsername';
  static const _promoBotUrl =
      'https://navo.social/$_promoBotUsername?start=invite_1985508121_socks';

  Widget _botPromoCard() {
    final c = context.colors;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.control),
        onTap: () => unawaited(openLink(context, _promoBotUrl)),
        child: Ink(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadius.control),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                context.colors.action.withValues(alpha: 0.14),
                context.colors.action.withValues(alpha: 0.06),
              ],
            ),
            border: Border.all(
              color: context.colors.action.withValues(alpha: 0.22),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: context.colors.action.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(AppRadius.control),
                      ),
                      alignment: Alignment.center,
                      child: AppIcon(
                        HeroAppIcons.flash,
                        size: 18,
                        color: context.colors.action,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            AppStrings.t(AppStringKeys.proxyBotPromoTitle),
                            style: AppTextStyle.bodyLarge(
                              c.textPrimary,
                              weight: AppTextWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            _promoBotHandle,
                            style: AppTextStyle.footnote(
                              context.colors.action,
                              weight: AppTextWeight.semibold,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  AppStrings.t(AppStringKeys.proxyBotPromoBody),
                  style: AppTextStyle.footnote(
                    c.textSecondary,
                  ).copyWith(height: 1.35),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: NavoGlassButton(
                    prominent: true,
                    onPressed: () => unawaited(openLink(context, _promoBotUrl)),
                    child: Text(
                      AppStrings.t(AppStringKeys.proxyBotPromoCta),
                      style: const TextStyle(
                        fontSize: AppTextSize.body,
                        fontWeight: AppTextWeight.bold,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Full-page add/edit proxy editor — type segments + borderless fields.
class ProxyEditView extends StatefulWidget {
  const ProxyEditView({
    super.key,
    this.allowOfflineSave = false,
    this.proxyId,
    this.initial,
    this.keepEnabled = true,
  });

  final bool allowOfflineSave;
  final int? proxyId;
  final ProxyConfig? initial;
  final bool keepEnabled;

  bool get isEditing => initial != null && proxyId != null;

  @override
  State<ProxyEditView> createState() => _ProxyEditViewState();
}

class _ProxyEditViewState extends State<ProxyEditView> {
  late String _type;
  late final TextEditingController _server;
  late final TextEditingController _port;
  late final TextEditingController _username;
  late final TextEditingController _password;
  late final TextEditingController _secret;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    _type = initial?.type ?? 'socks5';
    _server = TextEditingController(text: initial?.server ?? '');
    _port = TextEditingController(
      text: initial != null && initial.port > 0 ? '${initial.port}' : '',
    );
    _username = TextEditingController(text: initial?.username ?? '');
    _password = TextEditingController(text: initial?.password ?? '');
    _secret = TextEditingController(text: initial?.secret ?? '');
    for (final ctl in [_server, _port, _username, _password, _secret]) {
      ctl.addListener(() => setState(() {}));
    }
  }

  @override
  void dispose() {
    for (final ctl in [_server, _port, _username, _password, _secret]) {
      ctl.dispose();
    }
    super.dispose();
  }

  bool get _valid {
    final server = _server.text.trim();
    if (_type == 'webproxy') {
      return WebProxyAddress.tryParse(server) != null &&
          WebProxyAddress.secretBytes(_secret.text) != null;
    }
    final port = int.tryParse(_port.text.trim()) ?? 0;
    if (server.isEmpty || port <= 0) return false;
    if (_type == 'mtproto') return _secret.text.trim().isNotEmpty;
    return true;
  }

  ProxyConfig get _config => ProxyConfig(
    configured: true,
    enabled: widget.isEditing ? widget.keepEnabled : true,
    type: _type,
    server: _type == 'webproxy'
        ? WebProxyAddress.tryParse(_server.text)!.server
        : _server.text.trim(),
    port: _type == 'webproxy' ? 443 : int.parse(_port.text.trim()),
    username: _username.text.trim(),
    password: _password.text.trim(),
    secret: _secret.text.trim(),
  );

  Future<void> _save() async {
    if (!_valid || _saving) return;
    ProxyAutoSwitch.shared.markManualSelection();
    setState(() => _saving = true);
    final config = _config;
    final proxyId = widget.proxyId;
    if (config.isWebProxy || widget.initial?.isWebProxy == true) {
      try {
        if (config.isWebProxy) {
          await WebProxyStore.save(
            config,
            replaceId: proxyId != null && proxyId < 0 ? proxyId : null,
          );
          if (config.enabled) {
            if (TdClient.shared.requestClientId != 0) {
              await TdClient.shared.applyProxyConfig(config);
            }
            await ProxyConfig.save(config);
          }
          if (proxyId != null && proxyId > 0) {
            await TdClient.shared.query({
              '@type': 'removeProxy',
              'proxy_id': proxyId,
            });
          }
        } else {
          if (config.enabled) {
            await TdClient.shared.applyProxyConfig(config);
            await ProxyConfig.save(config);
          } else {
            await TdClient.shared.ensureProxyConfigOnAllSlots(config);
          }
          if (proxyId != null && proxyId < 0) {
            await WebProxyStore.remove(proxyId);
          }
        }
        await ProxyOwnershipStore.shared.replaceUserIdentity(
          widget.initial?.pingIdentity,
          config.pingIdentity,
        );
        if (mounted) Navigator.of(context).pop(true);
      } catch (_) {
        if (mounted) {
          setState(() => _saving = false);
          showToast(context, AppStringKeys.proxyEditFailed);
        }
      }
      return;
    }
    if (widget.allowOfflineSave && !widget.isEditing) {
      await ProxyConfig.save(config.copy(enabled: true));
      await ProxyOwnershipStore.shared.markUserOwned(config.pingIdentity);
      unawaited(TdClient.shared.applySavedProxyToAllSlots());
      if (mounted) Navigator.of(context).pop(true);
      return;
    }
    try {
      if (widget.isEditing && proxyId != null) {
        await _editExisting(proxyId, config);
        if (widget.keepEnabled) {
          await ProxyConfig.save(config.copy(enabled: true));
          unawaited(TdClient.shared.applySavedProxyToAllSlots());
        }
      } else {
        await TdClient.shared.applyProxyConfig(config.copy(enabled: true));
        await ProxyConfig.save(config.copy(enabled: true));
      }
      await ProxyOwnershipStore.shared.replaceUserIdentity(
        widget.initial?.pingIdentity,
        config.pingIdentity,
      );
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      debugPrint('🌐 [Navo] save proxy failed: ${error.runtimeType}');
      if (mounted) {
        setState(() => _saving = false);
        showToast(
          context,
          AppStrings.t(
            widget.isEditing
                ? AppStringKeys.proxyEditFailed
                : AppStringKeys.proxyAddFailed,
          ),
        );
      }
    }
  }

  Future<void> _editExisting(int proxyId, ProxyConfig config) async {
    final enable = widget.keepEnabled;
    await TdClient.shared
        .query(config.editProxyRequest(proxyId: proxyId, enable: enable))
        .timeout(const Duration(seconds: 8));
  }

  @override
  Widget build(BuildContext context) {
    final mtproto = _type == 'mtproto' || _type == 'webproxy';
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(
              title: AppStrings.t(
                widget.isEditing
                    ? AppStringKeys.proxyEditProxy
                    : AppStringKeys.proxyAddProxy,
              ),
              trailing: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _save,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Text(
                    AppStrings.t(AppStringKeys.accentColorPickerSave),
                    style: AppTextStyle.bodyLarge(
                      _valid
                          ? context.colors.action
                          : context.colors.action.withValues(alpha: 0.4),
                      weight: AppTextWeight.semibold,
                    ),
                  ),
                ),
              ),
            ),
            Expanded(
              child: NavoPageContent(
                child: ListView(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  children: [
                    _segments(),
                    const SizedBox(height: 14),
                    _card([
                      _field(
                        _server,
                        AppStrings.t(AppStringKeys.proxyServer),
                        AppStrings.t(AppStringKeys.proxyHostOrIp),
                      ),
                      if (_type != 'webproxy') ...[
                        const InsetDivider(leadingInset: 16),
                        _field(
                          _port,
                          AppStrings.t(AppStringKeys.proxyPort),
                          '0-65535',
                          number: true,
                        ),
                      ],
                    ]),
                    const SizedBox(height: 14),
                    if (mtproto)
                      _card([
                        _field(
                          _secret,
                          AppStrings.t(AppStringKeys.proxySecret),
                          'secret',
                        ),
                      ])
                    else
                      _card([
                        _field(
                          _username,
                          AppStrings.t(AppStringKeys.editProfileUsername),
                          AppStrings.t(AppStringKeys.proxyOptional),
                        ),
                        const InsetDivider(leadingInset: 16),
                        _field(
                          _password,
                          AppStrings.t(AppStringKeys.proxyPassword),
                          AppStrings.t(AppStringKeys.proxyOptional),
                          secure: true,
                        ),
                      ]),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _segments() {
    final c = context.colors;
    const types = [
      ('socks5', 'SOCKS5'),
      ('http', 'HTTP'),
      ('mtproto', 'MTProto'),
      ('webproxy', 'WEB'),
    ];
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12),
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: c.searchFill,
        borderRadius: BorderRadius.circular(AppRadius.small),
      ),
      child: Row(
        children: [
          for (final t in types)
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => setState(() => _type = t.$1),
                child: Container(
                  height: 32,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: _type == t.$1
                        ? surfaceFill(context)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(AppRadius.small),
                  ),
                  child: Text(
                    t.$2,
                    style: AppTextStyle.callout(
                      _type == t.$1 ? c.textPrimary : c.textSecondary,
                      weight: _type == t.$1
                          ? AppTextWeight.semibold
                          : AppTextWeight.regular,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _card(List<Widget> children) => SettingsCard.rows(children: children);

  Widget _field(
    TextEditingController controller,
    String label,
    String hint, {
    bool number = false,
    bool secure = false,
  }) {
    final c = context.colors;
    return SizedBox(
      height: 52,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            SizedBox(
              width: 72,
              child: Text(label, style: AppTextStyle.bodyLarge(c.textPrimary)),
            ),
            Expanded(
              child: TextField(
                controller: controller,
                obscureText: secure,
                keyboardType: number ? TextInputType.number : null,
                inputFormatters: number
                    ? [FilteringTextInputFormatter.digitsOnly]
                    : null,
                autocorrect: false,
                enableSuggestions: false,
                textAlign: TextAlign.right,
                style: AppTextStyle.bodyLarge(c.textPrimary),
                cursorColor: context.colors.action,
                decoration: InputDecoration(
                  isCollapsed: true,
                  border: InputBorder.none,
                  hintText: hint,
                  hintStyle: TextStyle(color: c.textTertiary),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
