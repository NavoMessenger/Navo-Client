//
//  td_client.dart
//
//  A thread-safe Dart wrapper around TDLib's `tdjson` JSON client, with
//  multi-account support — the Flutter port of the Swift `TDLibClient`.
//
//  TDLib lets one process host several independent clients (one per account),
//  each created via td_create_client_id() and bootstrapped with its own
//  database directory. A single background **isolate** pumps events for ALL
//  clients (each event carries "@client_id") back to the main isolate, which:
//   • resolves the matching `query` (responses tagged with our "@extra")
//   • bootstraps any client asking for parameters
//   • broadcasts the ACTIVE client's updates to UI subscribers
//
//  Accounts are identified by a stable integer "slot" persisted in
//  SharedPreferences; slot 0 uses the legacy "tdlib" directory so an existing
//  login keeps working. Client ids are per-process and recreated each launch.
//

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app/startup_trace.dart';
import '../app/thermal_work_metrics.dart';
import '../platform/widget_storage.dart';
import '../config/secrets.dart';
import '../notifications/notification_accounts.dart';
import '../settings/api_credentials_config.dart';
import '../settings/proxy_config.dart';
import '../settings/web_proxy/web_proxy_store.dart';
import '../settings/web_proxy/web_proxy_transport.dart';
import 'account_persistence_queue.dart';
import 'json_helpers.dart';
import 'proxy_application.dart';
import 'slot_quarantine.dart';
import 'snapshot_retention.dart';
import 'td_bindings.dart';
import 'td_pending_requests.dart';
import 'saved_topic_index.dart';
import 'td_read_cache.dart';
import 'td_receive_isolate.dart';
import 'td_startup_operation.dart';
import 'td_unread_cache.dart';
import 'typed_update_dispatcher.dart';
import 'user_read_refresh.dart';

export 'td_unread_cache.dart' show TdUnreadCounts;

/// An error returned by TDLib (its "error" object).
class TdError implements Exception {
  TdError(Map<String, dynamic> object)
    : code = object.integer('code') ?? 0,
      message = object.str('message') ?? 'Unknown TDLib error';

  final int code;
  final String message;

  @override
  String toString() => 'TDLib error $code: $message';
}

@immutable
class CatalogProxyApplyRecord {
  const CatalogProxyApplyRecord({
    required this.clientId,
    required this.identity,
    required this.proxyId,
    required this.created,
    required this.enabled,
  });

  final int clientId;
  final String? identity;
  final int? proxyId;
  final bool created;
  final bool enabled;
}

@immutable
class CatalogProxyApplyReport {
  const CatalogProxyApplyReport(this.records);

  final List<CatalogProxyApplyRecord> records;

  CatalogProxyApplyRecord? forClient(int clientId) {
    for (final record in records) {
      if (record.clientId == clientId) return record;
    }
    return null;
  }

  bool get anyEnabled => records.any((record) => record.enabled);
}

class TdSessionRestoreException implements Exception {
  const TdSessionRestoreException(this.message);

  final String message;

  @override
  String toString() => message;
}

class _TdSessionStringInfo {
  const _TdSessionStringInfo({
    required this.rawSize,
    required this.dcId,
    required this.apiId,
    required this.testMode,
    required this.userId,
    required this.isBot,
  });

  final int rawSize;
  final int dcId;
  final int apiId;
  final bool testMode;
  final int userId;
  final bool isBot;
}

/// One TDLib update with the account identity preserved.
///
/// UI consumers intentionally keep using [TdClient.subscribe], which only
/// exposes the active account. Account-scoped background services such as the
/// notification bridge use this stream so inactive accounts aren't dropped.
@immutable
class TdScopedUpdate {
  const TdScopedUpdate({
    required this.slot,
    required this.clientId,
    required this.update,
  });

  final int slot;
  final int clientId;
  final Map<String, dynamic> update;
}

class TdClient {
  TdClient._() : _testQuery = null;

  @visibleForTesting
  TdClient.forTesting({
    required Map<int, int> clients,
    required Future<Map<String, dynamic>> Function(Map<String, dynamic>, int)
    query,
    int activeSlot = 0,
  }) : _testQuery = query {
    _clientForSlot.addAll(clients);
    _slotForClient.addAll({
      for (final entry in clients.entries) entry.value: entry.key,
    });
    _activeSlot = activeSlot;
    _activeClientId = clients[activeSlot] ?? 0;
  }
  final Future<Map<String, dynamic>> Function(Map<String, dynamic>, int)?
  _testQuery;

  @visibleForTesting
  void applyUpdateForTesting(Map<String, dynamic> update) => _route(update);

  @visibleForTesting
  void activateForTesting(int slot) {
    _activeSlot = slot;
    _activeClientId = _clientForSlot[slot] ?? 0;
    _unreadCacheChanged.add(null);
  }

  static final TdClient shared = TdClient._();

  // Lazy: only opened when first used, so demo/simulator builds (no tdjson) can
  // touch the singleton (e.g. read activeSlot) without resolving symbols.
  late final TdBindings _bindings = TdBindings.open();

  bool _isRunning = false;
  final startup = TdStartupOperation();
  String startupStage = 'idle';
  ReceivePort? _receiveExitPort;
  Timer? _debugReceiveTimer;
  Isolate? _receiveIsolate;
  ReceivePort? _fromIsolate;
  StreamSubscription? _fromIsolateSub;
  SendPort? _receiveAckPort;
  Completer<SendPort>? _receiveControlReady;
  int _lastReceiveBatchSize = 0;
  Duration _lastReceiveBatchAge = Duration.zero;

  /// Client ids still waiting for `authorizationStateClosed` during [shutdown].
  Set<int>? _pendingCloseClientIds;
  Completer<void>? _allClientsClosed;
  Future<void>? _shutdownFuture;
  Future<void>? _androidPushShutdownFuture;

  // Request/response correlation, keyed by the "@extra" we attach.
  final _pending = TdPendingRequests();
  int _extraCounter = 0;
  int _recoveryGeneration = 0;

  // Multicast of the ACTIVE account's updates.
  final _updates = TypedUpdateDispatcher<Map<String, dynamic>>(
    (event) => event.type ?? '',
  );
  final _allUpdates = TypedUpdateDispatcher<TdScopedUpdate>(
    (event) => event.update.type ?? '',
  );
  final Map<int, Map<String, dynamic>> _latestChatFoldersByClient = {};

  /// Active emoji reactions from `updateActiveEmojiReactions` (per client).
  final Map<int, List<String>> _activeEmojiReactionsByClient = {};

  /// Main-list unmuted unread totals for every client (active + background).
  final _readCache = TdReadCache();

  SavedTopicIndex savedTopics(int client) => _readCache.savedTopics(client);

  Future<void> loadSavedTopics(int client) {
    final index = savedTopics(client);
    return index.loadMore(() async {
      try {
        await queryTo({
          '@type': 'loadSavedMessagesTopics',
          'limit': 100,
        }, client);
      } on TdError catch (error) {
        if (error.code != 404) rethrow;
        index.exhausted = true;
      }
    });
  }

  Map<String, int> get readCacheSnapshot => _readCache.debugSnapshot;

  void setReadCacheRetentionMode(SnapshotRetentionMode mode) =>
      _readCache.setRetentionMode(mode);

  /// Entity-layer eviction must end the read cache's independent strong
  /// reference too. Slot lookup keeps the eviction inside the owning account.
  void evictReadEntity(int slot, String entityType, int id) {
    final client = _clientForSlot[slot];
    if (client != null) _readCache.evictEntity(client, entityType, id);
  }

  final _latestSubscriptionUpdates = <(int, String), Map<String, dynamic>>{};

  Map<String, dynamic>? cachedRead(
    Map<String, dynamic> request, {
    int? clientId,
  }) => _readCache.cached(clientId ?? requestClientId, request);

  Map<String, dynamic>? latestUpdate(String type, {int? clientId}) =>
      _latestSubscriptionUpdates[(clientId ?? requestClientId, type)];

  bool isGroupCallEnded(int id, {int? clientId}) =>
      _readCache.isCallEnded(clientId ?? requestClientId, id);

  final _unreadCache = TdUnreadCache();
  final _unreadRefreshes = <int, Future<void>>{};
  final StreamController<void> _unreadCacheChanged = StreamController.broadcast(
    sync: true,
  );
  final StreamController<int> _authorizationReadySlots =
      StreamController.broadcast(sync: true);
  final StreamController<int> _clientCreated = StreamController.broadcast(
    sync: true,
  );
  final StreamController<int> _activeClientChanged = StreamController.broadcast(
    sync: true,
  );
  final Map<int, Completer<void>> _clientClosedWaiters = {};
  final Set<int> _closedClientIds = {};
  final Map<int, String> _connectionStateByClient = {};
  final Set<int> _readySlots = {};
  final Set<int> _transientSlots = {};
  final Set<int> _quarantiningSlots = {};
  final Map<int, Future<void>> _forgottenSlotClosures = {};
  int _slotHighWater = 0;

  /// TDLib chat ids are scoped to the client that resolved them.
  final Map<int, Map<String, int>> _chatIdByUsernameByClient = {};
  static final Object _scopedClientZoneKey = Object();

  // Accounts
  final Map<int, int> _clientForSlot = {};
  final Map<int, int> _slotForClient = {};
  final Map<int, String> _deviceModelOverrideBySlot = {};
  int _activeClientId = 0;
  int _activeSlot = 0;
  List<int> _slots = [0];
  final AccountPersistenceQueue _accountPersistence = AccountPersistenceQueue();
  final Completer<void> _startupConfiguration = Completer<void>();

  late SharedPreferences _prefs;
  String _supportDir = '';

  static const _slotsKey = 'drachma.accountSlots';
  static const _activeKey = 'drachma.activeSlot';
  static const _liveClientIdsKey = 'drachma.debugLiveClientIds';

  int get activeSlot => _activeSlot;
  int get recoveryGeneration => _recoveryGeneration;
  bool get hasActiveClient => _activeClientId != 0;

  /// Live TDLib clients, including accounts kept connected in the background.
  int get liveClientCount => _clientForSlot.length;

  /// Clients whose close handshake has not completed yet.
  int get closingClientCount =>
      _clientClosedWaiters.values.where((waiter) => !waiter.isCompleted).length;
  bool get isShuttingDown => _shutdownFuture != null;
  Future<void> get startupConfigurationReady => _startupConfiguration.future;
  bool get isStartupConfigurationReady => _startupConfiguration.isCompleted;

  /// 当前账号的 TDLib 是否已就绪（已登录且连接完成）。
  bool get isActiveAccountReady => _readySlots.contains(_activeSlot);
  List<int> get configuredSlots => List.unmodifiable(_slots);

  int get requestClientId =>
      Zone.current[_scopedClientZoneKey] as int? ?? _activeClientId;

  bool get isRequestClientActive => requestClientId == _activeClientId;

  Future<T> runWithClient<T>(int clientId, Future<T> Function() action) {
    if (clientId == 0 || !_slotForClient.containsKey(clientId)) {
      return Future<T>.error(StateError('TDLib account is unavailable'));
    }
    return runZoned(action, zoneValues: {_scopedClientZoneKey: clientId});
  }

  /// Session cache for one TDLib client (case-insensitive username).
  int? cachedChatIdForUsername(String username, {int? clientId}) {
    final u = username.trim().toLowerCase();
    if (u.isEmpty) return null;
    return _chatIdByUsernameByClient[clientId ?? requestClientId]?[u];
  }

  void cacheChatIdForUsername(String username, int chatId, {int? clientId}) {
    if (chatId <= 0) return;
    final u = username.trim().toLowerCase();
    if (u.isEmpty) return;
    (_chatIdByUsernameByClient[clientId ?? requestClientId] ??= {})[u] = chatId;
  }

  void evictCachedChatIdForUsername(String username, {int? clientId}) {
    final id = clientId ?? requestClientId;
    final cache = _chatIdByUsernameByClient[id];
    cache?.remove(username.trim().toLowerCase());
    if (cache?.isEmpty ?? false) _chatIdByUsernameByClient.remove(id);
  }

  int? clientId(int slot) => _clientForSlot[slot];

  /// Optional lifecycle hooks for the foreground app's location publisher.
  /// Headless push clients never start location tracking.
  Future<void> Function(int clientId)? beforeLocationLogout;
  void Function(int slot)? onLocationSlotRemoved;

  /// Availability of a captured sending account, independent of foreground UI.
  bool isClientReady(int clientId) {
    final slot = _slotForClient[clientId];
    return slot != null &&
        _readySlots.contains(slot) &&
        _clientForSlot[slot] == clientId;
  }

  bool isTransientSlot(int slot) => _transientSlots.contains(slot);

  /// True only while [slot] still points at [clientId] and is the foreground
  /// account. Capturing both values prevents a logged-out slot from being
  /// mistaken for a later account that reused the same numeric slot.
  bool isClientActiveForSlot(int slot, int clientId) =>
      clientId != 0 &&
      _activeSlot == slot &&
      _activeClientId == clientId &&
      _clientForSlot[slot] == clientId;

  Map<String, dynamic>? get latestChatFoldersUpdate =>
      _latestChatFoldersByClient[_activeClientId];

  /// Telegram's currently active emoji reactions for the active account.
  /// Empty until the first `updateActiveEmojiReactions` (or [getCurrentState]
  /// recovery via [cacheActiveEmojiReactions]).
  bool get hasActiveEmojiReactions =>
      _activeEmojiReactionsByClient.containsKey(_activeClientId);

  List<String> get activeEmojiReactions => List.unmodifiable(
    _activeEmojiReactionsByClient[_activeClientId] ?? const <String>[],
  );

  /// Stores active emoji reactions for the active client (e.g. from
  /// `getCurrentState` when the live update was missed after a hot restart).
  void cacheActiveEmojiReactions(List<String> emojis) {
    final cid = _activeClientId;
    if (cid == 0) return;
    _activeEmojiReactionsByClient[cid] = List.unmodifiable(emojis);
  }

  /// Fires whenever any account's cached main-list unread totals change.
  Stream<void> get onUnreadCacheChanged => _unreadCacheChanged.stream;

  /// Fires with the slot index whenever any account reaches Ready
  /// (active or background). Used by [AccountStore] to keep the switcher in sync.
  Stream<int> get onAuthorizationReady => _authorizationReadySlots.stream;
  Stream<int> get onClientCreated => _clientCreated.stream;
  Stream<int> get onActiveClientChanged => _activeClientChanged.stream;

  String? latestConnectionStateType(int clientId) =>
      _connectionStateByClient[clientId];

  TdUnreadCounts unreadCountsForSlot(int slot) {
    final cid = _clientForSlot[slot];
    if (cid == null) return const TdUnreadCounts();
    return _unreadCache.counts(cid, const {'@type': 'chatListMain'});
  }

  int unreadChatCountForSlot(int slot) => unreadCountsForSlot(slot).chatCount;

  int unreadMessageCountForSlot(int slot) =>
      unreadCountsForSlot(slot).messageCount;

  TdUnreadCounts unreadCountsForActiveSlot() =>
      unreadCountsForSlot(_activeSlot);

  TdUnreadCounts unreadCountsForList(Map<String, dynamic> list, {int? slot}) {
    final client = _clientForSlot[slot ?? _activeSlot];
    return client == null
        ? const TdUnreadCounts()
        : _unreadCache.counts(client, list);
  }

  /// Explicit user refresh only. Normal startup/reconnect uses live cached totals.
  Future<void> refreshUnreadCounts({int? clientId}) {
    final client = clientId ?? _activeClientId;
    if (client == 0 || !_slotForClient.containsKey(client)) {
      return Future.value();
    }
    final pending = _unreadRefreshes[client];
    if (pending != null) return pending;
    final checkpoint = _unreadCache.revision;
    final generation = _unreadCache.generation(client);
    late final Future<void> future;
    future = Future<void>.microtask(() async {
      try {
        final state = await queryTo(
          {'@type': 'getCurrentState'},
          client,
          timeout: const Duration(seconds: 15),
        );
        if (!_slotForClient.containsKey(client)) return;
        if (generation != _unreadCache.generation(client)) {
          return;
        }
        var changed = false;
        for (final update
            in state.objects('updates') ?? <Map<String, dynamic>>[]) {
          changed =
              _unreadCache.ingest(client, update, checkpoint: checkpoint) ||
              changed;
        }
        if (changed) _unreadCacheChanged.add(null);
      } catch (_) {
        // Cached authoritative counts remain usable offline; retry on refresh/ready.
      } finally {
        if (identical(_unreadRefreshes[client], future)) {
          _unreadRefreshes.remove(client);
        }
      }
    });
    _unreadRefreshes[client] = future;
    return future;
  }

  // MARK: - Lifecycle

  /// Creates a client for every known account and starts the receive isolate.
  /// [initialSlots] is used only by a short-lived background push runtime. It
  /// prevents a single receiver-targeted wake from opening every account
  /// database before TDLib can process the payload.
  Future<void> start({Iterable<int>? initialSlots}) => startup.start(() async {
    try {
      await _initialize(initialSlots: initialSlots?.toSet());
      _isRunning = true;
      startupStage = 'ready';
      StartupTrace.shared.record('tdlib_receive_ready');
    } catch (error) {
      _isRunning = false;
      StartupTrace.shared.record('tdlib_start_failed', {
        'stage': startupStage,
        'error': error.runtimeType.toString(),
      });
      rethrow;
    }
  });

  Future<void> _initialize({Set<int>? initialSlots}) async {
    startupStage = 'configuration';

    // FATAL only. Verbosity 1 still dumps TDLib "ERROR" for unexpected Instant
    // View blocks (e.g. AI summary quotes inside album link previews) on every
    // searchChatMessages that returns such a message — noisy and not actionable.
    _bindings.execute(
      jsonEncode({'@type': 'setLogVerbosityLevel', 'new_verbosity_level': 0}),
    );

    _prefs = await SharedPreferences.getInstance();
    _supportDir = (await getApplicationSupportDirectory()).path;
    if (kDebugMode && _clientForSlot.isEmpty) await _closeStaleDebugClients();

    final stored =
        _prefs.getStringList(_slotsKey)?.map(int.parse).toList() ?? <int>[];
    var loaded = stored.isEmpty ? <int>[0] : stored;
    loaded = await _quarantineMalformedSessionStringSlots(loaded);
    if (_clientForSlot.isEmpty) {
      loaded = await _prepareHistoricalSlots(
        loaded,
        inspectDuplicates: initialSlots == null,
      );
    }
    _slotHighWater = math.max(_slotHighWater, loaded.fold<int>(0, math.max));
    final dataRoot = Directory('$_supportDir/tdlib');
    if (await dataRoot.exists()) {
      await for (final entry in dataRoot.list(followLinks: false)) {
        final match = RegExp(
          r'account-(\d+)',
        ).firstMatch(entry.path.split(Platform.pathSeparator).last);
        if (match != null) {
          _slotHighWater = math.max(_slotHighWater, int.parse(match[1]!));
        }
      }
    }
    if (initialSlots != null) {
      loaded = loaded.where(initialSlots.contains).toList(growable: false);
    }
    if (loaded.isEmpty) {
      throw StateError('startup_no_requested_tdlib_slot');
    }
    final storedActive = _prefs.getInt(_activeKey);
    final active = (storedActive != null && loaded.contains(storedActive))
        ? storedActive
        : loaded.first;

    if (_clientForSlot.isEmpty) {
      _slots = loaded;
      _activeSlot = active;
    }
    startupStage = 'clients';
    for (final slot in _slots) {
      // A failed bootstrap may already own clients. Reuse them: recreating
      // clients against the same database is unsafe without close confirmation.
      if (_clientForSlot.containsKey(slot)) continue;
      final cid = _bindings.createClientId();
      _clientForSlot[slot] = cid;
      _slotForClient[cid] = slot;
    }
    _activeClientId = _clientForSlot[_activeSlot] ?? 0;
    if (!_startupConfiguration.isCompleted) {
      _startupConfiguration.complete();
    }
    StartupTrace.shared.record('tdlib_configuration_ready', {
      'configured_slot_count': _slots.length,
      'active_slot': _activeSlot,
      'active_client_created': _activeClientId != 0,
    });
    if (kDebugMode) unawaited(_persistDebugLiveClientIds());

    // The first request "activates" each client; TDLib then emits its
    // updateAuthorizationState(authorizationStateWaitTdlibParameters).
    for (final cid in _clientForSlot.values) {
      _bindings.send(
        cid,
        jsonEncode({'@type': 'getOption', 'name': 'version'}),
      );
    }

    startupStage = 'receive';
    if (kDebugMode) {
      _startDebugReceivePump();
    } else if (_receiveIsolate == null) {
      // Spawn the dedicated receive isolate.
      await _fromIsolateSub?.cancel();
      _fromIsolate?.close();
      _receiveExitPort?.close();
      final exit = ReceivePort();
      _receiveExitPort = exit;
      exit.listen((_) {
        if (!identical(_receiveExitPort, exit)) return;
        _receiveIsolate = null;
        _isRunning = false;
        startup.receiveFailed();
        StartupTrace.shared.record('tdlib_receive_exited');
        final ready = _receiveControlReady;
        if (ready != null && !ready.isCompleted) {
          ready.completeError(StateError('startup_receive_exited'));
        }
      });
      final fromIsolate = ReceivePort();
      _fromIsolate = fromIsolate;
      _receiveControlReady = Completer<SendPort>();
      _receiveIsolate = await Isolate.spawn(
        tdReceiveEntry,
        fromIsolate.sendPort,
        debugName: 'TDLibReceive',
        onExit: exit.sendPort,
      );
      _fromIsolateSub = fromIsolate.listen((message) {
        if (message is SendPort) {
          _receiveAckPort = message;
          final ready = _receiveControlReady;
          if (ready != null && !ready.isCompleted) ready.complete(message);
        } else if (message is Map<String, dynamic>) {
          _route(message);
        } else if (message is List) {
          unawaited(_consumeReceiveBatch(message));
        } else if (message is String) {
          _routeRaw(message);
        }
      });
    }
    if (!kDebugMode) {
      await _receiveControlReady!.future.timeout(const Duration(seconds: 10));
      if (_receiveIsolate == null) throw StateError('startup_receive_exited');
    }
  }

  Future<void> recoverStartup() async {
    await start().timeout(const Duration(seconds: 15));
    final cid = _activeClientId;
    final slot = _activeSlot;
    if (cid == 0) throw StateError('startup_no_client');
    startupStage = 'authorization';
    final state = await queryTo(
      {'@type': 'getAuthorizationState'},
      cid,
      timeout: const Duration(seconds: 10),
    );
    if (cid != _activeClientId || slot != _activeSlot || isShuttingDown) return;
    final type = state['@type'];
    if (type == 'error') throw StateError('startup_authorization_failed');
    if (type == 'authorizationStateWaitTdlibParameters') _sendParameters(cid);
    _route({
      '@type': 'updateAuthorizationState',
      '@client_id': cid,
      'authorization_state': state,
    });
    startupStage = 'ready';
  }

  /// Orderly TDLib teardown: `close` every client, wait for
  /// `authorizationStateClosed`, then stop the receive pump. Process exit uses
  /// no deadline because proceeding without the closed state is unsafe.
  /// Idempotent — safe to call from tray Quit and `AppLifecycleListener`.
  Future<void> shutdown({Duration? timeout = const Duration(seconds: 2)}) {
    final current = _shutdownFuture;
    if (current != null) return current;
    late final Future<void> task;
    var succeeded = false;
    task = _shutdown(timeout).then((_) => succeeded = true).whenComplete(() {
      if (!succeeded && identical(_shutdownFuture, task)) {
        _shutdownFuture = null;
      }
    });
    _shutdownFuture = task;
    return task;
  }

  /// FlutterFire reuses its headless isolate across Android push callbacks.
  /// Unlike application exit, this owner must permit a later temporary runtime.
  /// Never reset after a deadline alone: all native clients and the receive
  /// pump must have actually closed before the next database open is permitted.
  Future<void> shutdownAndroidPushRuntime() {
    if (!Platform.isAndroid) {
      throw UnsupportedError('Android background push runtime only');
    }
    final current = _androidPushShutdownFuture;
    if (current != null) return current;
    late final Future<void> task;
    task = shutdown(timeout: null)
        .then((_) {
          startup.resetAfterConfirmedStop();
          _shutdownFuture = null;
        })
        .whenComplete(() {
          if (identical(_androidPushShutdownFuture, task)) {
            _androidPushShutdownFuture = null;
          }
        });
    _androidPushShutdownFuture = task;
    return task;
  }

  Future<void> _shutdown(Duration? timeout) async {
    await startup.beginStop();
    // Persist the final immutable account selection before TDLib starts
    // closing. This is shared by tray Quit, Cmd+Q and mobile detach.
    await flushAccountPersistence();

    if (!_isRunning && _clientForSlot.isEmpty) {
      await _stopReceivePump();
      return;
    }

    final pending = Set<int>.from(_clientForSlot.values);
    if (pending.isEmpty) {
      _isRunning = false;
      await _stopReceivePump();
      return;
    }

    final closed = Completer<void>();
    _allClientsClosed = closed;
    _pendingCloseClientIds = pending;

    Object? closeSendError;
    for (final cid in List<int>.from(pending)) {
      try {
        _bindings.send(cid, jsonEncode({'@type': 'close'}));
      } catch (error) {
        debugPrint('[Navo] td close failed for client $cid: $error');
        closeSendError ??= error;
        pending.remove(cid);
      }
    }

    if (closeSendError != null && timeout == null) {
      _pendingCloseClientIds = null;
      _allClientsClosed = null;
      throw StateError('TDLib client close request failed');
    }

    if (pending.isEmpty) {
      closed.complete();
    } else {
      if (timeout == null) {
        await closed.future;
      } else {
        try {
          await closed.future.timeout(timeout);
        } on TimeoutException {
          debugPrint(
            '[Navo] td shutdown timed out with ${pending.length} client(s) open',
          );
        }
      }
    }

    for (final cid in List<int>.from(_clientForSlot.values)) {
      _slotForClient.remove(cid);
      _latestChatFoldersByClient.remove(cid);
      _activeEmojiReactionsByClient.remove(cid);
      _unreadCache.removeClient(cid);
      _readCache.clearClient(cid);
      _latestSubscriptionUpdates.removeWhere((key, _) => key.$1 == cid);
    }
    _clientForSlot.clear();
    _pendingCloseClientIds = null;
    _allClientsClosed = null;
    _activeClientId = 0;

    _pending.failWhere((_, _) => true, StateError('TDLib shutting down'));

    _isRunning = false;
    await _stopReceivePump();
  }

  Future<void> _stopReceivePump() async {
    _debugReceiveTimer?.cancel();
    _debugReceiveTimer = null;
    final isolate = _receiveIsolate;
    ReceivePort? exitPort;
    Completer<void>? exited;
    if (isolate != null) {
      exitPort = ReceivePort();
      exited = Completer<void>();
      exitPort.listen((_) {
        if (!exited!.isCompleted) exited.complete();
      });
      isolate.addOnExitListener(exitPort.sendPort);
      // Let the receive isolate leave td_receive at its next bounded poll and
      // return normally. Killing an isolate while it is inside td_receive can
      // leave a native call racing tdjson process teardown.
      var control = _receiveAckPort;
      final ready = _receiveControlReady;
      if (control == null && ready != null) {
        final candidate = await Future.any<Object?>([
          ready.future,
          exited.future.then<Object?>((_) => null),
        ]);
        if (candidate is SendPort) control = candidate;
      }
      control?.send(false);
      try {
        // No forced kill here: an isolate killed inside td_receive is exactly
        // the native teardown race this shutdown barrier must prevent.
        await exited.future;
      } finally {
        isolate.removeOnExitListener(exitPort.sendPort);
        exitPort.close();
      }
    }
    await _fromIsolateSub?.cancel();
    _fromIsolateSub = null;
    _fromIsolate?.close();
    _fromIsolate = null;
    _receiveAckPort = null;
    _receiveControlReady = null;
    _receiveIsolate = null;
    _receiveExitPort?.close();
    _receiveExitPort = null;
  }

  Future<void> _consumeReceiveBatch(List<dynamic> envelope) async {
    try {
      if (envelope.length != 2 || envelope[1] is! List) return;
      final sentAtMicros = envelope[0] is int ? envelope[0] as int : 0;
      final items = envelope[1] as List<dynamic>;
      _lastReceiveBatchSize = items.length;
      if (sentAtMicros > 0) {
        final sentAt = DateTime.fromMicrosecondsSinceEpoch(sentAtMicros);
        final age = DateTime.now().difference(sentAt);
        _lastReceiveBatchAge = age.isNegative ? Duration.zero : age;
      }

      final slice = Stopwatch()..start();
      for (final item in items) {
        var routedResponse = false;
        try {
          if (item is Map<String, dynamic>) {
            routedResponse = item.containsKey('@extra');
            _route(item);
          } else if (item is Map) {
            final typed = Map<String, dynamic>.from(item);
            routedResponse = typed.containsKey('@extra');
            _route(typed);
          } else if (item is String) {
            // Raw responses are decoded by _routeRaw; inspect only enough to
            // preserve the response/update scheduling boundary below.
            try {
              final decoded = jsonDecode(item);
              routedResponse = decoded is Map && decoded.containsKey('@extra');
            } catch (_) {}
            _routeRaw(item);
          }
        } catch (error, stackTrace) {
          debugPrint('[Navo] TDLib batch routing failed: $error\n$stackTrace');
        }
        if (routedResponse) {
          // ReceivePort used to deliver one TD object per event turn. Let a
          // completed query continuation ingest its response before a later
          // updateFile in this batch; otherwise an active response followed by
          // a terminal update can be observed in reverse by file waiters.
          await Future<void>.value();
        }
        // Keep input ordering but yield periodically so a sync update burst
        // cannot monopolize Flutter's main isolate for an entire frame.
        if (slice.elapsedMicroseconds >= 4000) {
          await Future<void>.delayed(Duration.zero);
          slice.reset();
        }
      }
    } finally {
      // Exactly one batch is allowed in flight. The receive isolate does not
      // decode/send another batch until this ACK arrives.
      _receiveAckPort?.send(true);
    }
  }

  // MARK: - Account management

  /// Creates a fresh account slot (a new TDLib client + database directory)
  /// and returns its slot index. Does not change the active account.
  int addSlot() {
    final newSlot = _nextSlot();
    final cid = _bindings.createClientId();
    _slots.add(newSlot);
    _clientForSlot[newSlot] = cid;
    _slotForClient[cid] = newSlot;
    unawaited(_persist());
    if (kDebugMode) unawaited(_persistDebugLiveClientIds());
    _bindings.send(cid, jsonEncode({'@type': 'getOption', 'name': 'version'}));
    _clientCreated.add(cid);
    return newSlot;
  }

  /// Recreates the active TDLib client after an unexpected Closed update while
  /// preserving the slot and its database directory.
  ///
  /// Normal process shutdown is explicitly excluded. A closed client ID cannot
  /// be reused, but its on-disk authorization remains valid for a new client.
  bool restartActiveClientPreservingData() {
    if (isShuttingDown || !_slots.contains(_activeSlot)) return false;
    final slot = _activeSlot;
    final previousClientId = _clientForSlot[slot];
    if (previousClientId != null) {
      _failPendingForClient(
        previousClientId,
        StateError('TDLib client restarted after unexpected close'),
      );
      _slotForClient.remove(previousClientId);
      _latestChatFoldersByClient.remove(previousClientId);
      _activeEmojiReactionsByClient.remove(previousClientId);
      _unreadCache.removeClient(previousClientId);
      _readCache.clearClient(previousClientId);
      _latestSubscriptionUpdates.removeWhere(
        (key, _) => key.$1 == previousClientId,
      );
      _connectionStateByClient.remove(previousClientId);
    }
    _readySlots.remove(slot);
    final clientId = _bindings.createClientId();
    _clientForSlot[slot] = clientId;
    _slotForClient[clientId] = slot;
    _activeClientId = clientId;
    _recoveryGeneration += 1;
    _bindings.send(
      clientId,
      jsonEncode({'@type': 'getOption', 'name': 'version'}),
    );
    _clientCreated.add(clientId);
    if (kDebugMode) unawaited(_persistDebugLiveClientIds());
    StartupTrace.shared.record('tdlib_client_restarted', {'slot': slot});
    return true;
  }

  Future<int> restoreSessionSlot(
    String sessionString, {
    bool reuseExisting = true,
    bool activate = true,
  }) async {
    final trimmedSessionString = sessionString.trim();
    if (trimmedSessionString.isEmpty) {
      throw ArgumentError.value(sessionString, 'sessionString', 'is empty');
    }
    final info = _decodeSessionString(trimmedSessionString);
    if (reuseExisting) {
      final existingSlot = await _readySlotForUserId(info.userId);
      if (existingSlot != null) {
        if (activate) setActive(existingSlot);
        return existingSlot;
      }
    }
    return _restoreImportedSessionSlot(
      trimmedSessionString,
      info.userId,
      activate: activate,
    );
  }

  Future<void> acceptLoginQrLink(String link) async {
    await query({
      '@type': 'confirmQrCodeAuthentication',
      'link': link,
    }).timeout(const Duration(seconds: 20));
  }

  Future<void> completeSessionPassword(
    int slot, {
    required String password,
    required int expectedUserId,
  }) async {
    final cid = clientId(slot);
    if (cid == null) {
      throw ArgumentError.value(slot, 'slot', 'is not configured');
    }
    await queryTo({
      '@type': 'checkAuthenticationPassword',
      'password': password,
    }, cid).timeout(const Duration(seconds: 20));
    await _waitForRestoredSessionReady(slot, cid, expectedUserId);
  }

  Future<TdFreshSessionResult> createFreshSessionFromSlot(
    int sourceSlot, {
    bool activate = true,
    String? deviceModel,
  }) async {
    final sourceClientId = clientId(sourceSlot);
    if (sourceClientId == null) {
      throw ArgumentError.value(sourceSlot, 'sourceSlot', 'is not configured');
    }
    final me = await queryTo({
      '@type': 'getMe',
    }, sourceClientId).timeout(const Duration(seconds: 5));
    final expectedUserId = me.int64('id');
    if (expectedUserId == null) {
      throw StateError('Source session did not return a user id');
    }
    return _createFreshSessionWithQrLogin(
      sourceClientId: sourceClientId,
      expectedUserId: expectedUserId,
      activate: activate,
      deviceModel: deviceModel,
    );
  }

  Future<int> _restoreImportedSessionSlot(
    String sessionString,
    int expectedUserId, {
    required bool activate,
  }) async {
    final newSlot = _nextSlot();
    final dbDir = Directory(_databaseDirectory(newSlot));
    if (await dbDir.exists()) {
      await dbDir.delete(recursive: true);
    }
    await dbDir.create(recursive: true);
    final sessionFile = File('${dbDir.path}/td.binlog');
    _bindings.importSessionString(sessionString, sessionFile.path);

    final cid = _bindings.createClientId();
    if (!_slots.contains(newSlot)) _slots.add(newSlot);
    if (!activate) _transientSlots.add(newSlot);
    _clientForSlot[newSlot] = cid;
    _slotForClient[cid] = newSlot;
    if (kDebugMode) unawaited(_persistDebugLiveClientIds());
    _bindings.send(cid, jsonEncode({'@type': 'getOption', 'name': 'version'}));
    _clientCreated.add(cid);
    try {
      await _waitForRestoredSessionReady(newSlot, cid, expectedUserId);
      if (activate) setActive(newSlot);
      await _persist();
      return newSlot;
    } catch (error) {
      // Never delete an imported auth key while TDLib may still be using it.
      // A close timeout leaves the slot on disk for startup recovery.
      await discardTransientSlot(newSlot);
      if (_isRequestAborted(error)) {
        throw const TdSessionRestoreException(
          'Saved account session is invalid or has been revoked',
        );
      }
      rethrow;
    }
  }

  Future<TdFreshSessionResult> _createFreshSessionWithQrLogin({
    required int sourceClientId,
    required int expectedUserId,
    required bool activate,
    String? deviceModel,
  }) async {
    final newSlot = _nextSlot();
    final dbDir = Directory(_databaseDirectory(newSlot));
    if (await dbDir.exists()) {
      await dbDir.delete(recursive: true);
    }
    await dbDir.create(recursive: true);

    final cid = _bindings.createClientId();
    if (!_slots.contains(newSlot)) _slots.add(newSlot);
    if (!activate) _transientSlots.add(newSlot);
    if (deviceModel != null && deviceModel.trim().isNotEmpty) {
      _deviceModelOverrideBySlot[newSlot] = deviceModel.trim();
    }
    _clientForSlot[newSlot] = cid;
    _slotForClient[cid] = newSlot;
    if (kDebugMode) unawaited(_persistDebugLiveClientIds());
    _bindings.send(cid, jsonEncode({'@type': 'getOption', 'name': 'version'}));
    _clientCreated.add(cid);
    try {
      await _waitForQrLoginReady(cid);
      await queryTo({
        '@type': 'requestQrCodeAuthentication',
        'other_user_ids': const <int>[],
      }, cid).timeout(const Duration(seconds: 10));
      final link = await _waitForQrLoginLink(cid);
      await queryTo({
        '@type': 'confirmQrCodeAuthentication',
        'link': link,
      }, sourceClientId).timeout(const Duration(seconds: 20));
      final ready = await _waitForFreshSessionReadyOrInteractive(
        newSlot,
        cid,
        expectedUserId,
      );
      if (activate) setActive(newSlot);
      await _persist();
      return TdFreshSessionResult(slot: newSlot, needsInteractiveLogin: !ready);
    } catch (error) {
      await discardTransientSlot(newSlot);
      if (_isRequestAborted(error)) {
        throw const TdSessionRestoreException(
          'Saved account session is invalid or has been revoked',
        );
      }
      rethrow;
    }
  }

  Future<bool> _waitForFreshSessionReadyOrInteractive(
    int slot,
    int clientId,
    int expectedUserId,
  ) async {
    final deadline = DateTime.now().add(const Duration(seconds: 20));
    while (DateTime.now().isBefore(deadline)) {
      final state = await queryTo({
        '@type': 'getAuthorizationState',
      }, clientId).timeout(const Duration(seconds: 3));
      switch (state.type) {
        case 'authorizationStateWaitTdlibParameters':
          _sendParameters(clientId);
        case 'authorizationStateReady':
          await _verifyRestoredSessionStable(slot, clientId, expectedUserId);
          return true;
        case 'authorizationStateWaitPremiumPurchase':
        case 'authorizationStateWaitEmailAddress':
        case 'authorizationStateWaitEmailCode':
        case 'authorizationStateWaitCode':
        case 'authorizationStateWaitPassword':
        case 'authorizationStateWaitRegistration':
          return false;
        case 'authorizationStateWaitPhoneNumber':
          throw StateError(
            'Fresh account session is not authorized for slot $slot',
          );
        case 'authorizationStateWaitOtherDeviceConfirmation':
          // The target client can briefly keep reporting the QR confirmation
          // state after the source session has accepted the login token. Keep
          // waiting for the real interactive state, otherwise the login UI
          // exposes a QR code that has already been handled internally.
          break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    throw TimeoutException(
      'Timed out creating fresh account session for slot $slot',
    );
  }

  Future<void> _waitForQrLoginReady(int clientId) async {
    final deadline = DateTime.now().add(const Duration(seconds: 20));
    while (DateTime.now().isBefore(deadline)) {
      final state = await queryTo({
        '@type': 'getAuthorizationState',
      }, clientId).timeout(const Duration(seconds: 3));
      switch (state.type) {
        case 'authorizationStateWaitTdlibParameters':
          _sendParameters(clientId);
        case 'authorizationStateWaitPhoneNumber':
        case 'authorizationStateWaitOtherDeviceConfirmation':
          return;
        case 'authorizationStateReady':
          throw StateError('New account slot is already authorized');
        case 'authorizationStateWaitPremiumPurchase':
        case 'authorizationStateWaitEmailAddress':
        case 'authorizationStateWaitEmailCode':
        case 'authorizationStateWaitCode':
        case 'authorizationStateWaitPassword':
        case 'authorizationStateWaitRegistration':
          throw StateError(
            'New account slot is already in an interactive login state: ${state.type}',
          );
      }
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    throw TimeoutException('Timed out preparing QR login client');
  }

  Future<String> _waitForQrLoginLink(int clientId) async {
    final deadline = DateTime.now().add(const Duration(seconds: 20));
    while (DateTime.now().isBefore(deadline)) {
      final state = await queryTo({
        '@type': 'getAuthorizationState',
      }, clientId).timeout(const Duration(seconds: 3));
      switch (state.type) {
        case 'authorizationStateWaitTdlibParameters':
          _sendParameters(clientId);
        case 'authorizationStateWaitOtherDeviceConfirmation':
          final link = state.str('link') ?? '';
          if (link.isNotEmpty) return link;
        case 'authorizationStateReady':
          throw StateError('QR login target became ready before token relay');
      }
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    throw TimeoutException('Timed out waiting for QR login token');
  }

  Future<void> _waitForRestoredSessionReady(
    int slot,
    int clientId,
    int expectedUserId,
  ) async {
    final deadline = DateTime.now().add(const Duration(seconds: 20));
    while (DateTime.now().isBefore(deadline)) {
      final state = await queryTo({
        '@type': 'getAuthorizationState',
      }, clientId).timeout(const Duration(seconds: 3));
      switch (state.type) {
        case 'authorizationStateWaitTdlibParameters':
          _sendParameters(clientId);
        case 'authorizationStateReady':
          await _verifyRestoredSessionStable(slot, clientId, expectedUserId);
          return;
        case 'authorizationStateWaitPhoneNumber':
          throw StateError(
            'Restored account session is not authorized for slot $slot',
          );
        case 'authorizationStateWaitPremiumPurchase':
        case 'authorizationStateWaitEmailAddress':
        case 'authorizationStateWaitEmailCode':
        case 'authorizationStateWaitCode':
        case 'authorizationStateWaitPassword':
        case 'authorizationStateWaitRegistration':
        case 'authorizationStateWaitOtherDeviceConfirmation':
          throw const TdSessionRestoreException(
            'Saved account session requires reauthorization',
          );
      }
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    throw TimeoutException(
      'Timed out restoring account session for slot $slot',
    );
  }

  Future<void> _verifyRestoredSessionStable(
    int slot,
    int clientId,
    int expectedUserId,
  ) async {
    final me = await queryTo({
      '@type': 'getMe',
    }, clientId).timeout(const Duration(seconds: 5));
    final restoredUserId = me.int64('id');
    if (restoredUserId != expectedUserId) {
      throw TdSessionRestoreException(
        'Restored account user mismatch for slot $slot: expected $expectedUserId, got $restoredUserId',
      );
    }

    for (var i = 0; i < 10; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
      final state = await queryTo({
        '@type': 'getAuthorizationState',
      }, clientId).timeout(const Duration(seconds: 2));
      if (state.type == 'authorizationStateReady') continue;
      throw TdSessionRestoreException(
        'Restored account session closed during verification for slot $slot: ${state.type}',
      );
    }
  }

  Future<File> sessionFileForSlot(int slot) async {
    if (_supportDir.isEmpty) {
      _supportDir = (await getApplicationSupportDirectory()).path;
    }
    return File('${_databaseDirectory(slot)}/td.binlog');
  }

  Future<List<int>> _prepareHistoricalSlots(
    List<int> saved, {
    bool inspectDuplicates = true,
  }) async {
    final quarantine = SlotQuarantine(_supportDir);
    final kept = saved.toSet().toList();
    _slotHighWater = math.max(
      _prefs.getInt('navo.slotHighWater.v1') ?? 0,
      kept.fold<int>(0, math.max),
    );
    await _prefs.setInt('navo.slotHighWater.v1', _slotHighWater);
    // A staged quarantine must complete before native clients reopen its files.
    for (final record in await quarantine.pending()) {
      kept.remove(record['slot']);
      await _prefs.setStringList(_slotsKey, kept.map((s) => '$s').toList());
      await quarantine.finish(record);
    }
    if (kept.isEmpty) kept.add(_nextSlot());
    final active = kept.contains(_prefs.getInt(_activeKey))
        ? _prefs.getInt(_activeKey)!
        : kept.first;
    final protected = <int>{active};
    for (final key in [
      'drachma.pendingSlot',
      'drachma.pendingReturnSlot',
      'drachma.iCloudReplacement.sourceSlot',
      'drachma.iCloudReplacement.targetSlot',
    ]) {
      final slot = _prefs.getInt(key);
      if (slot != null) protected.add(slot);
    }
    final identities = <int, String>{};
    if (inspectDuplicates && _bindings.supportsSessionStringBackup) {
      final api = ApiCredentialsConfig.fromPrefs(_prefs);
      for (final slot in kept) {
        try {
          // Native export reads a snapshot of the CLOSED binlog. Never import
          // a credential or start a second client to establish equivalence.
          final value = _bindings.exportSessionString(
            '${_databaseDirectory(slot)}/td.binlog',
            apiId: api.isUsable ? api.apiId : Secrets.apiId,
            testMode: false,
            userId: 0,
          );
          final info = _decodeSessionString(value);
          final bytes = base64Url.decode(base64Url.normalize(value));
          identities[slot] =
              '${info.userId}:${info.dcId}:${info.testMode}:'
              '${sha256.convert(bytes.sublist(6, 262))}';
          bytes.fillRange(0, bytes.length, 0);
        } catch (_) {
          // Unknown, encrypted, incomplete or unreadable data stays in place.
        }
      }
    }
    final duplicates = duplicateAuthorizationSlots(
      identities,
      activeSlot: active,
      protectedSlots: protected,
    );
    for (final slot in duplicates.keys) {
      final record = await quarantine.stage(slot, 'duplicate_authorization');
      kept.remove(slot);
      await _prefs.setStringList(_slotsKey, kept.map((s) => '$s').toList());
      await quarantine.finish(record);
    }
    await _prefs.setStringList(_slotsKey, kept.map((s) => '$s').toList());
    await _prefs.setInt(_activeKey, active);
    StartupTrace.shared.record('slot_offline_audit', {
      'configured_before': saved.length,
      'inspected_authorizations': identities.length,
      'duplicate_slots_quarantined': duplicates.length,
      'configured_after': kept.length,
    });
    return kept;
  }

  /// Close first, journal and detach second, move files last. A timeout keeps
  /// both the slot and its data. No logOut, terminateSession or backup deletion.
  Future<void> quarantineSlot(int slot, {required String reason}) async {
    if (slot == _activeSlot ||
        !_slots.contains(slot) ||
        !_quarantiningSlots.add(slot)) {
      throw StateError(
        'Account slot is active, absent or already quarantining',
      );
    }
    try {
      await closeSlotAndWait(slot);
      final quarantine = SlotQuarantine(_supportDir);
      final record = await quarantine.stage(slot, reason);
      _slots.remove(slot);
      _transientSlots.remove(slot);
      _deviceModelOverrideBySlot.remove(slot);
      await _persist();
      await quarantine.finish(record);
      StartupTrace.shared.record('slot_quarantined', {
        'slot': slot,
        'reason': reason,
      });
    } finally {
      _quarantiningSlots.remove(slot);
    }
  }

  Future<List<int>> _quarantineMalformedSessionStringSlots(
    List<int> slots,
  ) async {
    final kept = <int>[];
    var changed = false;
    for (final slot in slots) {
      final dbDir = Directory(_databaseDirectory(slot));
      final sessionFile = File('${dbDir.path}/td.binlog');
      if (slot != 0 && !await sessionFile.exists()) {
        // Drop from the switcher list but do not wipe the directory — a missing
        // binlog can be transient (crash before flush). Preserve files under a
        // quarantine name for recovery / debugging.
        changed = true;
        debugPrint(
          '🔑 [Navo] dropping incomplete account slot $slot from list '
          '(quarantining files, not deleting)',
        );
        await _quarantineDirectoryIfPresent(dbDir, 'incomplete');
        continue;
      }
      if (!await _isMalformedSessionStringBinlog(sessionFile)) {
        kept.add(slot);
        continue;
      }
      changed = true;
      debugPrint(
        '🔑 [Navo] quarantining malformed restored session slot $slot',
      );
      // Isolate the binlog for every slot (including non-0) — never wipe the
      // whole account tree on a heuristic false positive.
      try {
        if (await sessionFile.exists()) {
          await sessionFile.rename(
            '${sessionFile.path}.malformed-session-string',
          );
        }
      } on FileSystemException catch (error) {
        debugPrint(
          '🔑 [Navo] failed to rename malformed binlog for slot $slot: $error',
        );
        await _quarantineDirectoryIfPresent(dbDir, 'malformed');
      }
    }
    final normalized = kept.isEmpty ? <int>[0] : kept;
    if (changed) {
      await _prefs.setStringList(
        _slotsKey,
        normalized.map((slot) => slot.toString()).toList(),
      );
      final active = _prefs.getInt(_activeKey);
      if (active == null || !normalized.contains(active)) {
        await _prefs.setInt(_activeKey, normalized.first);
      }
    }
    return normalized;
  }

  Future<void> _quarantineDirectoryIfPresent(
    Directory directory,
    String reason,
  ) async {
    try {
      if (!await directory.exists()) return;
      final dest = Directory('${directory.path}.$reason-quarantine');
      if (await dest.exists()) {
        await dest.delete(recursive: true);
      }
      await directory.rename(dest.path);
    } on FileSystemException catch (error) {
      if (error.osError?.errorCode != 2) {
        debugPrint('🔑 [Navo] quarantine rename failed: $error');
      }
    }
  }

  Future<void> _deleteDirectoryIfPresent(Directory directory) async {
    try {
      if (await directory.exists()) {
        await directory.delete(recursive: true);
      }
    } on FileSystemException catch (error) {
      if (error.osError?.errorCode != 2) rethrow;
    }
  }

  bool _isRequestAborted(Object error) =>
      error is TdError &&
      error.code == 500 &&
      error.message.toLowerCase().contains('request aborted');

  Future<bool> _isMalformedSessionStringBinlog(File file) async {
    if (!await file.exists()) return false;
    final input = await file.open();
    try {
      final bytes = await input.read(64);
      if (bytes.length < 32) return false;
      final hasDefaultPmcMagic = bytes[14] == 0x28 && bytes[15] == 0x2a;
      final hasAuthKey =
          bytes[29] == 0x61 &&
          bytes[30] == 0x75 &&
          bytes[31] == 0x74 &&
          bytes[32] == 0x68;
      return hasDefaultPmcMagic && hasAuthKey;
    } finally {
      await input.close();
    }
  }

  Future<String> exportSessionStringForSlot(
    int slot, {
    required int userId,
  }) async {
    final source = await sessionFileForSlot(slot);
    if (!await source.exists()) {
      throw StateError('No TDLib session file found for account slot $slot');
    }

    if (!_bindings.supportsSessionStringBackup) {
      throw UnsupportedError('TDLib session string backup is unavailable');
    }

    final api = ApiCredentialsConfig.fromPrefs(_prefs);
    final useCustomApi = api.isUsable;
    final apiId = useCustomApi ? api.apiId : Secrets.apiId;
    final sessionString = _bindings.exportSessionString(
      source.path,
      apiId: apiId,
      testMode: false,
      userId: userId,
    );
    if (sessionString.trim().isEmpty) {
      throw StateError('TDLib session string backup is empty');
    }
    final info = _decodeSessionString(sessionString);
    if (info.apiId != apiId) {
      throw StateError(
        'TDLib session string API id mismatch: expected $apiId, got ${info.apiId}',
      );
    }
    if (info.userId != userId) {
      throw StateError(
        'TDLib session string user mismatch: expected $userId, got ${info.userId}',
      );
    }
    debugPrint(
      '🔑 [Navo] session string backup size: '
      '${sessionString.length} chars, ${info.rawSize} bytes, '
      'dc ${info.dcId}',
    );
    return sessionString;
  }

  void validateSessionString(String sessionString, {int? expectedUserId}) {
    final info = _decodeSessionString(sessionString);
    if (expectedUserId != null && info.userId != expectedUserId) {
      throw StateError(
        'TDLib session string user mismatch: expected $expectedUserId, got ${info.userId}',
      );
    }
  }

  Future<int?> _readySlotForUserId(int userId) async {
    for (final entry in _clientForSlot.entries) {
      try {
        final state = await queryTo({
          '@type': 'getAuthorizationState',
        }, entry.value).timeout(const Duration(seconds: 2));
        if (state.type != 'authorizationStateReady') continue;
        final me = await queryTo({
          '@type': 'getMe',
        }, entry.value).timeout(const Duration(seconds: 3));
        if (me.int64('id') == userId) return entry.key;
      } catch (_) {
        continue;
      }
    }
    return null;
  }

  static _TdSessionStringInfo _decodeSessionString(String sessionString) {
    final normalized = sessionString.trim();
    if (normalized.isEmpty) {
      throw const FormatException('TDLib session string is empty');
    }

    final Uint8List bytes;
    try {
      bytes = base64Url.decode(base64Url.normalize(normalized));
    } on FormatException catch (error) {
      throw FormatException(
        'TDLib session string is not valid base64url',
        error,
      );
    }

    const rawLength = 271;
    if (bytes.length != rawLength) {
      throw FormatException(
        'TDLib session string decoded size is ${bytes.length}, expected $rawLength',
      );
    }

    final dcId = bytes[0];
    final apiId = ByteData.sublistView(bytes, 1, 5).getUint32(0);
    final testMode = bytes[5] != 0;
    final authKey = bytes.sublist(6, 262);
    final userId = ByteData.sublistView(bytes, 262, 270).getUint64(0);
    final isBot = bytes[270] != 0;

    if (dcId == 0) {
      throw const FormatException('TDLib session string has invalid DC id');
    }
    if (apiId == 0) {
      throw const FormatException('TDLib session string has invalid API id');
    }
    if (userId == 0) {
      throw const FormatException('TDLib session string has invalid user id');
    }
    if (authKey.every((byte) => byte == 0)) {
      throw const FormatException('TDLib session string has an empty auth key');
    }

    return _TdSessionStringInfo(
      rawSize: bytes.length,
      dcId: dcId,
      apiId: apiId,
      testMode: testMode,
      userId: userId,
      isBot: isBot,
    );
  }

  /// Routes future query/send/broadcast to the given account slot.
  void setActive(int slot) {
    if (_quarantiningSlots.contains(slot)) return;
    final cid = _clientForSlot[slot];
    if (cid == null) return;
    final changed = slot != _activeSlot;
    _activeSlot = slot;
    _activeClientId = cid;
    if (changed) _activeClientChanged.add(cid);
    unawaited(_persist());
    // Proxy settings are shared — re-apply the global prefs to this client
    // every switch (not once), so accounts stay on the same proxy.
    unawaited(_applySavedProxyToClient(cid));
    // Let badge consumers reload the newly active account's cached totals.
    if (changed) _unreadCacheChanged.add(null);
  }

  /// Discards an account slot: closes its TDLib client and forgets it, so it
  /// no longer appears in the switcher. Used to drop a freshly-added account
  /// whose login was aborted. Refuses to remove the active slot (switch away
  /// first) to avoid leaving the UI pointed at a dead client.
  void removeSlot(int slot) {
    if (slot == _activeSlot || !_slots.contains(slot)) return;
    _closeAndForgetSlot(slot);
    unawaited(_persist());
    if (kDebugMode) unawaited(_persistDebugLiveClientIds());
  }

  /// Removes a hidden restore/backup slot and its local database without
  /// revoking the Telegram authorization represented by that slot.
  Future<void> discardTransientSlot(int slot) async {
    if (slot == _activeSlot || !_slots.contains(slot)) {
      throw StateError('Cannot discard the active or unknown account slot');
    }
    if (_clientForSlot[slot] != null) await closeSlotAndWait(slot);
    unawaited(NotificationAccounts.shared.revoke(slot));
    _deviceModelOverrideBySlot.remove(slot);
    _slots.remove(slot);
    _transientSlots.remove(slot);
    await _persist();
    await deleteSlotData(slot);
    if (kDebugMode) unawaited(_persistDebugLiveClientIds());
  }

  /// Properly logs out one Telegram session and waits until TDLib confirms
  /// that its database is closed. Callers may delete the slot only afterwards.
  Future<void> logOutSlotAndWait(
    int slot, {
    Duration timeout = const Duration(seconds: 20),
  }) async {
    final clientId = _clientForSlot[slot];
    if (clientId == null || _closedClientIds.contains(clientId)) return;
    final existing = _clientClosedWaiters[clientId];
    final waiter = existing ?? Completer<void>();
    _clientClosedWaiters[clientId] = waiter;
    Object? requestError;
    if (existing == null) {
      try {
        await queryTo(
          {'@type': 'logOut'},
          clientId,
          timeout: const Duration(seconds: 12),
        );
      } catch (error) {
        requestError = error;
      }
    }
    if (!_closedClientIds.contains(clientId) && !waiter.isCompleted) {
      if (requestError != null) {
        if (identical(_clientClosedWaiters[clientId], waiter)) {
          _clientClosedWaiters.remove(clientId);
        }
        Error.throwWithStackTrace(requestError, StackTrace.current);
      }
      await waiter.future.timeout(timeout);
    }
  }

  /// Waits for TDLib to flush and close a hidden client before its authorization
  /// key is exported, imported elsewhere, or its database is deleted.
  Future<void> closeSlotAndWait(
    int slot, {
    Duration timeout = const Duration(seconds: 15),
  }) async {
    if (slot == _activeSlot) {
      throw StateError('Cannot close the active account slot');
    }
    final clientId = _clientForSlot[slot];
    if (clientId == null) return;
    onLocationSlotRemoved?.call(slot);
    if (!_closedClientIds.contains(clientId)) {
      final existing = _clientClosedWaiters[clientId];
      final waiter = existing ?? Completer<void>();
      _clientClosedWaiters[clientId] = waiter;
      if (existing == null) {
        _failPendingForClient(clientId, StateError('TDLib account is closing'));
        _bindings.send(clientId, jsonEncode({'@type': 'close'}));
      }
      await waiter.future.timeout(timeout);
    }
    if (_clientForSlot[slot] == clientId) {
      _clientForSlot.remove(slot);
      _slotForClient.remove(clientId);
      _chatIdByUsernameByClient.remove(clientId);
      _latestChatFoldersByClient.remove(clientId);
      _activeEmojiReactionsByClient.remove(clientId);
      _connectionStateByClient.remove(clientId);
      _unreadCache.removeClient(clientId);
      _readCache.clearClient(clientId);
      _latestSubscriptionUpdates.removeWhere((key, _) => key.$1 == clientId);
    }
    _closedClientIds.remove(clientId);
  }

  /// Deletes the local TDLib data for a forgotten slot without contacting
  /// Telegram. Slot 0 is the legacy base directory, so keep account-* child
  /// directories for other slots while removing slot-0 files.
  Future<void> deleteSlotData(int slot) async {
    if (slot == _activeSlot || _quarantiningSlots.contains(slot)) {
      throw StateError('Cannot delete an active or quarantining slot');
    }
    // Legacy callers forget the UI slot synchronously. Its native client can
    // still be flushing SQLite; deletion must wait for the captured client ID.
    final closing = _forgottenSlotClosures[slot];
    if (closing != null) await closing;
    if (_clientForSlot.containsKey(slot)) await closeSlotAndWait(slot);
    final dbDir = Directory(_databaseDirectory(slot));
    if (!await dbDir.exists()) return;
    if (slot != 0) {
      await _deleteDirectoryIfPresent(dbDir);
      return;
    }

    await for (final entity in dbDir.list(followLinks: false)) {
      final name = entity.path.split(Platform.pathSeparator).last;
      if (name.startsWith('account-')) continue;
      if (entity is Directory) {
        await _deleteDirectoryIfPresent(entity);
      } else {
        try {
          await entity.delete();
        } on FileSystemException catch (error) {
          if (error.osError?.errorCode != 2) rethrow;
        }
      }
    }
  }

  /// Drops the current active slot and replaces it with a clean login client.
  /// Used when the last account is cancelled/logged out: internally TDLib still
  /// needs one active client, but the account switcher can remain empty.
  int replaceActiveWithFreshLoginSlot() {
    final oldSlot = _activeSlot;
    final newSlot = addSlot();
    setActive(newSlot);
    if (_slots.contains(oldSlot)) {
      _closeAndForgetSlot(oldSlot);
      unawaited(_persist());
      if (kDebugMode) unawaited(_persistDebugLiveClientIds());
    }
    return newSlot;
  }

  void _closeAndForgetSlot(int slot) {
    onLocationSlotRemoved?.call(slot);
    unawaited(NotificationAccounts.shared.revoke(slot));
    _closeClientForSlot(slot);
    _deviceModelOverrideBySlot.remove(slot);
    _slots.remove(slot);
    _transientSlots.remove(slot);
  }

  void _closeClientForSlot(int slot) {
    final cid = _clientForSlot.remove(slot);
    if (cid != null) {
      _chatIdByUsernameByClient.remove(cid);
      _failPendingForClient(cid, StateError('TDLib account closed'));
      if (!_closedClientIds.remove(cid)) {
        final waiter = _clientClosedWaiters.putIfAbsent(
          cid,
          Completer<void>.new,
        );
        final closed = waiter.future.timeout(const Duration(seconds: 15));
        _forgottenSlotClosures[slot] = closed;
        // Keep the failed future for deletion callers, while close-only UI
        // paths do not create an unhandled asynchronous exception.
        unawaited(closed.catchError((Object _) {}));
        _bindings.send(cid, jsonEncode({'@type': 'close'}));
      }
      _slotForClient.remove(cid);
      _latestChatFoldersByClient.remove(cid);
      _activeEmojiReactionsByClient.remove(cid);
      _unreadCache.removeClient(cid);
      _readCache.clearClient(cid);
      _latestSubscriptionUpdates.removeWhere((key, _) => key.$1 == cid);
      _unreadCacheChanged.add(null);
    }
  }

  Future<void> _persist() {
    final snapshot = AccountPersistenceSnapshot(
      // Hidden credentials must not be reopened automatically after a crash.
      // A subsequent explicit recovery imports a single fresh temporary copy.
      slots: _slots.where((slot) => !_transientSlots.contains(slot)).toList(),
      activeSlot: _activeSlot,
    );
    return _accountPersistence.enqueue(snapshot, (captured) async {
      await _prefs.setStringList(
        _slotsKey,
        captured.slots.map((slot) => slot.toString()).toList(growable: false),
      );
      await _prefs.setInt(_activeKey, captured.activeSlot);
    });
  }

  /// Waits until the last queued slots/active-slot snapshot is on disk.
  Future<void> flushAccountPersistence() => _accountPersistence.flush();

  // Reserve before any await: concurrent imports must never allocate or erase
  // the same directory, including directories left by interrupted operations.
  int _nextSlot() {
    final slot = ++_slotHighWater;
    unawaited(_prefs.setInt('navo.slotHighWater.v1', slot));
    return slot;
  }

  /// The database directory for a slot. Slot 0 keeps the legacy path so an
  /// existing single-account login is preserved.
  String _databaseDirectory(int slot) {
    final base = '$_supportDir/tdlib';
    return slot == 0 ? base : '$base/account-$slot';
  }

  // MARK: - Routing (on the main isolate)

  void _route(Map<String, dynamic> object) {
    // Responses to our requests carry the "@extra" we attached (any client).
    final extra = object.str('@extra');
    if (extra != null) {
      final pending = _pending.take(extra);
      if (pending != null) {
        final completer = pending.completer;
        if (object.type == 'error') {
          completer.completeError(TdError(object));
        } else {
          completer.complete(object);
        }
      }
      // A response whose request expired or whose account was closed is still
      // a response, not an update. Never leak a late @extra object into the
      // broadcast update stream where view models could retain or misapply it.
      return;
    }

    final clientId = object.integer('@client_id') ?? -1;
    if (clientId >= 0) {
      WidgetStorageControl.consumeUpdate(clientId, object);
      _readCache.ingest(clientId, object);
      if ((object.type == 'updateRecentStickers' &&
              object.boolean('is_attached') != true) ||
          (object.type == 'updateInstalledStickerSets' &&
              object.obj('sticker_type')?.type == 'stickerTypeRegular')) {
        _latestSubscriptionUpdates[(clientId, object.type!)] = object;
      }
      if (const {
        'updateOwnedStarCount',
        'updateActiveEmojiReactions',
        'updateAccentColors',
        'updateProfileAccentColors',
        'updateEmojiChatThemes',
        'updateSavedAnimations',
        'updateFavoriteStickers',
      }.contains(object.type)) {
        _latestSubscriptionUpdates[(clientId, object.type!)] = object;
      }
    }
    // Bootstrap ANY client that asks for parameters, so every account
    // initializes and stays logged in (not just the active one).
    if (object.type == 'updateAuthorizationState') {
      final state = object.obj('authorization_state')?.type;
      if (state == 'authorizationStateWaitTdlibParameters') {
        _sendParameters(clientId);
      } else if (state == 'authorizationStateReady') {
        final slot = _slotForClient[clientId];
        if (slot != null) {
          _authorizationReadySlots.add(slot);
          _readySlots.add(slot);
        }
      } else if (state == 'authorizationStateLoggingOut' ||
          state == 'authorizationStateClosing') {
        final slot = _slotForClient[clientId];
        if (slot != null) _readySlots.remove(slot);
      } else if (state == 'authorizationStateClosed') {
        _closedClientIds.add(clientId);
        _failPendingForClient(
          clientId,
          StateError('TDLib client closed before responding'),
        );
        final slot = _slotForClient[clientId];
        if (slot != null) _readySlots.remove(slot);
        final waiter = _clientClosedWaiters.remove(clientId);
        if (waiter != null && !waiter.isCompleted) waiter.complete();
        final waiting = _pendingCloseClientIds;
        if (waiting != null && waiting.remove(clientId) && waiting.isEmpty) {
          final done = _allClientsClosed;
          if (done != null && !done.isCompleted) done.complete();
        }
      }
    }

    if (object.type == 'updateChatFolders') {
      _latestChatFoldersByClient[clientId] = object;
      final folders =
          object.objects('chat_folders') ??
          object.objects('chat_folder_infos') ??
          [];
      if (_unreadCache.retainFolders(clientId, {
        for (final folder in folders)
          if ((folder.integer('id') ?? folder.integer('chat_folder_id'))
              case final int id)
            id,
      })) {
        _unreadCacheChanged.add(null);
      }
    }
    if (object.type == 'updateConnectionState') {
      final type = object.obj('state')?.type;
      if (type != null) _connectionStateByClient[clientId] = type;
    }
    if (object.type == 'updateActiveEmojiReactions') {
      _activeEmojiReactionsByClient[clientId] = _emojisFromActiveEmojiUpdate(
        object,
      );
    }

    // Cache main-list unmuted unread for every account (including inactive).
    _ingestUnreadUpdate(clientId, object);

    final slot = _slotForClient[clientId];
    if (slot != null) {
      _allUpdates.add(
        TdScopedUpdate(slot: slot, clientId: clientId, update: object),
      );
    }

    // Only surface the active account's updates to the UI.
    if (clientId == _activeClientId) _updates.add(object);
  }

  void _ingestUnreadUpdate(int clientId, Map<String, dynamic> object) {
    if (clientId < 0) return;
    if (_unreadCache.ingest(clientId, object)) _unreadCacheChanged.add(null);
  }

  void _routeRaw(String message) {
    final object = jsonDecode(message);
    if (object is Map<String, dynamic>) _route(object);
  }

  void _startDebugReceivePump() {
    _debugReceiveTimer?.cancel();
    _debugReceiveTimer = Timer.periodic(const Duration(milliseconds: 33), (_) {
      for (var i = 0; i < 40; i++) {
        final event = _bindings.receive(0.0);
        if (event == null) break;
        _routeRaw(event);
      }
    });
  }

  Future<void> _closeStaleDebugClients() async {
    final ids = _prefs
        .getStringList(_liveClientIdsKey)
        ?.map(int.tryParse)
        .whereType<int>()
        .toList();
    if (ids == null || ids.isEmpty) return;
    await _prefs.remove(_liveClientIdsKey);
    // Hot restart resets Dart state but leaves native tdjson clients alive.
    // Closing them frees database locks so the new clients can bootstrap.
    for (final cid in ids) {
      try {
        _bindings.send(cid, jsonEncode({'@type': 'close'}));
      } catch (error) {
        debugPrint('[Navo] stale td close failed for client $cid: $error');
      }
    }
    // Drain close events; exit early on idle receives — do not spin the full
    // budget when clients are already gone (cold-feeling hot restart).
    final deadline = DateTime.now().add(const Duration(milliseconds: 250));
    var idleStreak = 0;
    while (DateTime.now().isBefore(deadline)) {
      final event = _bindings.receive(0.0);
      if (event == null) {
        idleStreak += 1;
        if (idleStreak >= 3) break;
        await Future<void>.delayed(const Duration(milliseconds: 16));
        continue;
      }
      idleStreak = 0;
      // Intentionally drop: these belong to dead clients from the prior run.
    }
  }

  Future<void> _persistDebugLiveClientIds() {
    return _prefs.setStringList(
      _liveClientIdsKey,
      _clientForSlot.values.map((id) => id.toString()).toList(),
    );
  }

  void _sendParameters(int clientId) {
    // Queue the offline route before parameters can start connection creation.
    // All subsequent OS path updates pass through the same per-client gate.
    if ((_desiredProxy?.isWebProxy ??
            (_prefs.getString('navo.proxy.type') == 'webproxy')) &&
        (_desiredProxy?.enabled ??
            (_prefs.getBool('navo.proxy.enabled') ?? false))) {
      _webNetworkGates.add(clientId);
      _bindings.send(
        clientId,
        jsonEncode({
          '@type': 'setNetworkType',
          'type': {'@type': 'networkTypeNone'},
        }),
      );
    }

    final slot = _slotForClient[clientId];
    if (slot == null) return;

    final dbDir = _databaseDirectory(slot);
    final filesDir = '$dbDir/files';
    final api = ApiCredentialsConfig.fromPrefs(_prefs);
    final useCustomApi = api.isUsable;

    _bindings.send(
      clientId,
      jsonEncode({
        '@type': 'setTdlibParameters',
        'use_test_dc': false,
        'database_directory': dbDir,
        'files_directory': filesDir,
        'use_file_database': true,
        'use_chat_info_database': true,
        'use_message_database': true,
        'use_secret_chats': true,
        'api_id': useCustomApi ? api.apiId : Secrets.apiId,
        'api_hash': useCustomApi ? api.apiHash.trim() : Secrets.apiHash,
        'system_language_code': _safeSystemLanguageCode(),
        'device_model': _deviceModelOverrideBySlot[slot] ?? _deviceModel(),
        'system_version': _safeSystemVersion(),
        'application_version': '1.0',
      }),
    );
    // Every account shares the same proxy prefs.
    unawaited(_applySavedProxyToClient(clientId));
  }

  /// Re-sends TDLib parameters for the active client. This is intentionally
  /// idempotent for development hot restart, where Dart state restarts while
  /// tdjson can still be waiting on the bootstrap request.
  void sendParametersForActiveClient() {
    final clientId = _activeClientId;
    if (clientId == 0) return;
    _sendParameters(clientId);
  }

  Future<void> applySavedProxyToActive() async {
    await applySavedProxyToAllSlots();
  }

  /// Applies the shared [ProxyConfig] prefs to every configured account slot.
  Future<void> applySavedProxyToAllSlots() async {
    final config = await ProxyConfig.load();
    await applyProxyConfig(config);
  }

  /// Adds/enables (or disables) [config] on every live TDLib client so multi-
  /// account sessions share one proxy setting.
  late final _proxyApplication = ProxyApplication(
    query: (request, id) =>
        queryTo(request, id, timeout: const Duration(seconds: 8)),
    isLive: _clientForSlot.containsValue,
  );
  bool _webTransportStarted = false;
  final Set<int> _webNetworkGates = {};
  final Map<int, String> _networkTypes = {};
  int _proxySelectionVersion = 0;
  ProxyConfig? get desiredProxy => _desiredProxy;
  ProxyConfig? _desiredProxy;
  int get proxySelectionVersion => _proxySelectionVersion;

  List<int> _proxyClients() => [
    if (_clientForSlot.containsValue(_activeClientId)) _activeClientId,
    ..._clientForSlot.values.where((id) => id != _activeClientId),
  ];

  Future<void> applyProxyConfig(
    ProxyConfig config, {
    bool Function()? isCurrent,
  }) async {
    if (!(isCurrent?.call() ?? true)) return;
    _desiredProxy = config;
    if (config.isWebProxy && config.enabled || _webTransportStarted) {
      _webNetworkGates.addAll(_proxyClients());
    }
    final selection = isCurrent == null
        ? ++_proxySelectionVersion
        : _proxySelectionVersion;
    final callerCurrent = isCurrent;
    bool current() =>
        selection == _proxySelectionVersion && (callerCurrent?.call() ?? true);
    final clients = _proxyClients();
    if (clients.isEmpty) throw StateError('TDLib client is not active yet');
    final active = _proxyApplication.forClient(
      clients.first,
      () =>
          _applyProxyConfigToClient(config, clients.first, isCurrent: current),
    );
    for (final id in clients.skip(1)) {
      unawaited(
        _proxyApplication
            .forClient(
              id,
              () => _applyProxyConfigToClient(config, id, isCurrent: current),
            )
            .catchError((Object error) {
              if (kDebugMode) {
                debugPrint('[proxy] background apply: ${error.runtimeType}');
              }
              return const AppliedProxy(null);
            }),
      );
    }
    await active;
  }

  /// Applies a built-in proxy while returning the exact records TDLib created
  /// or reused. TDLib may normalize MTProto secrets in its response, so the
  /// caller must classify these returned identities instead of assuming the
  /// directory identity survives unchanged.
  Future<CatalogProxyApplyReport> applyCatalogProxyConfig(
    ProxyConfig config, {
    bool Function()? isCurrent,
  }) async {
    if (!(isCurrent?.call() ?? true)) return const CatalogProxyApplyReport([]);
    _desiredProxy = config;
    if (config.isWebProxy && config.enabled || _webTransportStarted) {
      _webNetworkGates.addAll(_proxyClients());
    }
    final selection = isCurrent == null
        ? ++_proxySelectionVersion
        : _proxySelectionVersion;
    final callerCurrent = isCurrent;
    bool current() =>
        selection == _proxySelectionVersion && (callerCurrent?.call() ?? true);
    final clients = _proxyClients();
    if (clients.isEmpty) throw StateError('TDLib client is not active yet');
    return CatalogProxyApplyReport(
      List.unmodifiable(
        await Future.wait(
          clients.map(
            (id) => _proxyApplication.forClient(
              id,
              () => _applyCatalogProxyToClient(config, id, isCurrent: current),
            ),
          ),
        ),
      ),
    );
  }

  Future<CatalogProxyApplyRecord> _applyCatalogProxyToClient(
    ProxyConfig config,
    int clientId, {
    bool Function()? isCurrent,
  }) async {
    try {
      if (config.isWebProxy) {
        await _applyProxyConfigToClient(config, clientId, isCurrent: isCurrent);
        return CatalogProxyApplyRecord(
          clientId: clientId,
          identity: config.pingIdentity,
          proxyId: null,
          created: false,
          enabled: true,
        );
      }
      final applied = await _applyProxyConfigToClient(
        config,
        clientId,
        isCurrent: isCurrent,
      );
      final proxy = applied.proxy;
      return CatalogProxyApplyRecord(
        clientId: clientId,
        identity: proxy == null
            ? null
            : ProxyConfig.fromTdProxy(proxy).pingIdentity,
        proxyId: proxy?.integer('id'),
        created: applied.created,
        enabled: proxy != null,
      );
    } catch (error) {
      if (kDebugMode) debugPrint('[proxy] catalog apply: ${error.runtimeType}');
      return CatalogProxyApplyRecord(
        clientId: clientId,
        identity: null,
        proxyId: null,
        created: false,
        enabled: false,
      );
    }
  }

  /// Ensures a user-saved proxy exists in every live TDLib client without
  /// changing the active connection. Exact credentials are part of identity.
  Future<void> ensureProxyConfigOnAllSlots(ProxyConfig config) async {
    final clients = _clientForSlot.values.toList(growable: false);
    if (clients.isEmpty) {
      throw StateError('TDLib client is not active yet');
    }
    var anyOk = false;
    Object? lastError;
    for (final clientId in clients) {
      try {
        final response = await queryTo({
          '@type': 'getProxies',
        }, clientId).timeout(const Duration(seconds: 8));
        final exists = (response.objects('proxies') ?? const []).any(
          config.matchesTdProxy,
        );
        if (!exists) {
          await queryTo({
            '@type': 'addProxy',
            'proxy': config.tdProxy,
            'enable': false,
          }, clientId).timeout(const Duration(seconds: 8));
        }
        anyOk = true;
      } catch (error) {
        lastError = error;
      }
    }
    if (!anyOk && lastError != null) throw lastError;
  }

  /// Removes every TDLib proxy that matches [config] on all account slots.
  Future<void> removeMatchingProxyFromAllSlots(ProxyConfig config) async {
    for (final clientId in _clientForSlot.values) {
      try {
        final proxies = await queryTo({
          '@type': 'getProxies',
        }, clientId).timeout(const Duration(seconds: 8));
        for (final proxy
            in proxies.objects('proxies') ?? const <Map<String, dynamic>>[]) {
          if (!config.matchesTdProxy(proxy)) continue;
          final id = proxy.integer('id');
          if (id == null) continue;
          await queryTo({
            '@type': 'removeProxy',
            'proxy_id': id,
          }, clientId).timeout(const Duration(seconds: 8));
        }
      } catch (error) {
        debugPrint(
          '🌐 [Navo] removeMatchingProxy failed for client $clientId: '
          '${error.runtimeType}',
        );
      }
    }
  }

  Future<void> _applySavedProxyToClient(int clientId) => _proxyApplication
      .forClient(clientId, () async {
        // Read prefs inside the account queue: startup/account switch must not
        // replay a snapshot captured before a newer manual selection.
        final saved = _desiredProxy ?? await ProxyConfig.load();
        final config = _desiredProxy ?? saved;
        final selection = _proxySelectionVersion;
        await _applyProxyConfigToClient(
          config,
          clientId,
          isCurrent: () => selection == _proxySelectionVersion,
        );
      })
      .catchError((Object error) {
        if (kDebugMode) debugPrint('[proxy] saved apply: ${error.runtimeType}');
        // Never silently disable the user's proxy after a transient error.
      });

  Future<AppliedProxy> _applyProxyConfigToClient(
    ProxyConfig config,
    int clientId, {
    bool Function()? isCurrent,
  }) async {
    void check() {
      if (!(isCurrent?.call() ?? true)) {
        throw StateError('Proxy selection superseded');
      }
    }

    check();
    late AppliedProxy applied;
    if (config.isWebProxy && config.enabled) _webNetworkGates.add(clientId);
    if (_webNetworkGates.contains(clientId)) {
      await _queryUncached(
        {
          '@type': 'setNetworkType',
          'type': {'@type': 'networkTypeNone'},
        },
        clientId,
        timeout: const Duration(seconds: 8),
        recordNetworkType: false,
      );
      check();
    }
    if (config.isWebProxy && config.enabled) {
      _webTransportStarted = true;
      final runtime = await WebProxyTransport.shared.prepare(
        config,
        isCurrent: isCurrent,
      );
      check();
      applied = await _proxyApplication.apply(
        clientId,
        runtime,
        isCurrent: isCurrent,
      );
      check();
      // Remove only previously registered adapter records, never user proxies.
      await WebProxyStore.load();
      final records = await queryTo({'@type': 'getProxies'}, clientId);
      check();
      for (final record
          in records.objects('proxies') ?? const <Map<String, dynamic>>[]) {
        if (WebProxyStore.isRuntimeRecord(record) &&
            !runtime.matchesTdProxy(record)) {
          await queryTo({
            '@type': 'removeProxy',
            'proxy_id': record.integer('id'),
          }, clientId);
          check();
        }
      }
    } else {
      applied = await _proxyApplication.apply(
        clientId,
        config,
        isCurrent: isCurrent,
      );
      check();
      if (_webNetworkGates.contains(clientId)) {
        await WebProxyStore.load();
        final records = await queryTo({'@type': 'getProxies'}, clientId);
        check();
        for (final record
            in records.objects('proxies') ?? const <Map<String, dynamic>>[]) {
          if (WebProxyStore.isRuntimeRecord(record)) {
            await queryTo({
              '@type': 'removeProxy',
              'proxy_id': record.integer('id'),
            }, clientId);
            check();
          }
        }
      }
      if (_webTransportStarted) {
        await WebProxyTransport.shared.stop();
        _webTransportStarted = false;
      }
      check();
    }
    if (_webNetworkGates.remove(clientId)) {
      await queryTo({
        '@type': 'setNetworkType',
        'type': {'@type': _networkTypes[clientId] ?? 'networkTypeOther'},
      }, clientId);
    }
    return applied;
  }

  // MARK: - Sending

  /// Fire-and-forget request to the active account.
  void send(Map<String, dynamic> request) {
    ThermalWorkMetrics.shared.recordRequest(request['@type']);
    _bindings.send(_activeClientId, jsonEncode(request));
  }

  /// Fire-and-forget request to the client captured by a short-lived owner.
  /// This is primarily for teardown: an old page may close its old chat after
  /// an account switch, but must never redirect that request to the new one.
  void sendTo(Map<String, dynamic> request, int clientId) {
    if (clientId == 0) return;
    ThermalWorkMetrics.shared.recordRequest(request['@type']);
    _bindings.send(clientId, jsonEncode(request));
  }

  /// Sends a request to the active account and awaits its response.
  Future<Map<String, dynamic>> query(
    Map<String, dynamic> request, {
    bool refresh = false,
  }) {
    final client = requestClientId;
    final activeRequest =
        client == _activeClientId && Zone.current[_scopedClientZoneKey] == null;
    return queryTo(request, client, refresh: refresh).then((value) {
      if (activeRequest && client != _activeClientId) {
        throw StateError('Active TDLib account changed');
      }
      return value;
    });
  }

  /// Sends a request to a SPECIFIC client and awaits its response (used to read
  /// each account's identity for the switcher).
  Future<Map<String, dynamic>> queryTo(
    Map<String, dynamic> request,
    int clientId, {
    Duration timeout = const Duration(seconds: 45),
    bool refresh = false,
  }) {
    final stop = beforeLocationLogout;
    if (TdReadCache.methods.contains(request.type) ||
        TdReadCache.transientMethods.contains(request.type)) {
      return _readCache.read(
        clientId,
        request,
        () => _queryUncached(request, clientId, timeout: timeout),
        refresh: refresh || isUserReadRefresh,
        requestTimeout: timeout,
      );
    }
    return _readCache.runCommand(clientId, request, () {
      if (stop != null &&
          (request.type == 'logOut' || request.type == 'deleteAccount')) {
        return stop(
          clientId,
        ).then((_) => _queryUncached(request, clientId, timeout: timeout));
      }
      return _queryUncached(request, clientId, timeout: timeout);
    });
  }

  Future<Map<String, dynamic>> _queryUncached(
    Map<String, dynamic> request,
    int clientId, {
    required Duration timeout,
    bool recordNetworkType = true,
  }) {
    if (request.type == 'setNetworkType') {
      final type = request.obj('type')?.type ?? 'networkTypeOther';
      if (recordNetworkType) _networkTypes[clientId] = type;
      if (_webNetworkGates.contains(clientId)) {
        request = {
          '@type': 'setNetworkType',
          'type': {'@type': 'networkTypeNone'},
        };
      }
    }
    if (_testQuery != null) return _testQuery(request, clientId);
    final extra = _nextExtra();
    final tagged = {...request, '@extra': extra};
    final pending = _pending.add(
      extra,
      clientId: clientId,
      operation: request['@type'] as String? ?? 'unknown',
      timeout: timeout,
    );
    try {
      ThermalWorkMetrics.shared.recordRequest(request['@type']);
      _bindings.send(clientId, jsonEncode(tagged));
    } catch (error, stackTrace) {
      _pending.take(extra);
      Error.throwWithStackTrace(error, stackTrace);
    }
    return pending.completer.future;
  }

  void _failPendingForClient(int clientId, Object error) =>
      _pending.failWhere((id, _) => id == clientId, error);

  int get pendingRequestCount => _pending.length;

  Duration get oldestPendingRequestAge => _pending.oldestAge;

  /// Invalidates stale read-only futures after a system wake. Mutating and
  /// transfer operations intentionally remain alive so sends/uploads/downloads
  /// are not interrupted by resource recovery.
  void advanceRecoveryGeneration() {
    _recoveryGeneration++;
    _pending.failWhere(
      (_, operation) => _isRecoverableRead(operation),
      StateError('TDLib request invalidated by system wake'),
    );
  }

  static bool _isRecoverableRead(String operation) {
    return operation.startsWith('get') ||
        operation.startsWith('search') ||
        operation.startsWith('load') ||
        operation.startsWith('parse');
  }

  int get lastReceiveBatchSize => _lastReceiveBatchSize;

  Duration get lastReceiveBatchAge => _lastReceiveBatchAge;

  /// Synchronous, network-free request (e.g. log level). Returns parsed JSON.
  Map<String, dynamic>? execute(Map<String, dynamic> request) {
    final result = _bindings.execute(jsonEncode(request));
    if (result == null) return null;
    final decoded = jsonDecode(result);
    return decoded is Map<String, dynamic> ? decoded : null;
  }

  String _nextExtra() {
    _extraCounter += 1;
    return 'drachma_$_extraCounter';
  }

  // MARK: - Updates (multicast)

  /// A fresh stream of the ACTIVE account's TDLib updates.
  Stream<Map<String, dynamic>> subscribe({Set<String>? types}) =>
      _updates.watch(types: types);

  /// A fresh stream of updates from every configured account.
  Stream<TdScopedUpdate> subscribeAll({Set<String>? types}) =>
      _allUpdates.watch(types: types);

  Map<String, int> get updateDispatchSnapshot => {
    for (final entry in _updates.debugSnapshot.entries)
      'active_${entry.key}': entry.value,
    for (final entry in _allUpdates.debugSnapshot.entries)
      'all_${entry.key}': entry.value,
  };

  final List<({int slot, int clientId, Map<String, dynamic> update})>
  _localUpdateQueue = [];
  bool _localUpdateFlushScheduled = false;

  /// Broadcasts a local state correction to the same subscribers as TDLib
  /// updates. Use this only after sending the corresponding TDLib request, so
  /// list and badge UI can converge immediately while waiting for TDLib's
  /// eventual aggregate updates.
  ///
  /// Re-entrancy-safe: the sync broadcast controller forbids `add` while it
  /// is already dispatching (a listener such as ChatViewModel calling this
  /// from inside an update handler crashed with "Cannot fire new event").
  /// Events are queued and flushed in a microtask instead, preserving order.
  void emitLocalUpdate(
    Map<String, dynamic> update, {
    int? sourceSlot,
    int? sourceClientId,
  }) {
    final slot = sourceSlot ?? _activeSlot;
    final clientId = sourceClientId ?? _activeClientId;
    if (!isClientActiveForSlot(slot, clientId)) return;
    _localUpdateQueue.add((slot: slot, clientId: clientId, update: update));
    if (_localUpdateFlushScheduled) return;
    _localUpdateFlushScheduled = true;
    scheduleMicrotask(_flushLocalUpdates);
  }

  void _flushLocalUpdates() {
    _localUpdateFlushScheduled = false;
    final pending =
        List<({int slot, int clientId, Map<String, dynamic> update})>.from(
          _localUpdateQueue,
        );
    _localUpdateQueue.clear();
    for (final item in pending) {
      if (_updates.isClosed) return;
      if (!isClientActiveForSlot(item.slot, item.clientId)) continue;
      _allUpdates.add(
        TdScopedUpdate(
          slot: item.slot,
          clientId: item.clientId,
          update: item.update,
        ),
      );
      _updates.add(item.update);
    }
  }

  String _safeSystemLanguageCode() {
    try {
      final code = Platform.localeName.split('_').first.trim();
      return code.isEmpty ? 'en' : code;
    } catch (_) {
      return 'en';
    }
  }

  String _safeSystemVersion() {
    try {
      final version = Platform.operatingSystemVersion.trim();
      return version.isEmpty ? Platform.operatingSystem : version;
    } catch (_) {
      return Platform.operatingSystem;
    }
  }

  String _deviceModel() {
    if (Platform.isIOS) return 'iPhone';
    if (Platform.isMacOS) return 'Mac';
    if (Platform.isWindows || Platform.isLinux) return 'Desktop';
    return 'Android';
  }

  static List<String> _emojisFromActiveEmojiUpdate(
    Map<String, dynamic> object,
  ) {
    final raw = object['emojis'];
    if (raw is! List) return const [];
    final out = <String>[];
    for (final e in raw) {
      if (e is String && e.isNotEmpty) out.add(e);
    }
    return List.unmodifiable(out);
  }
}

class TdFreshSessionResult {
  const TdFreshSessionResult({
    required this.slot,
    required this.needsInteractiveLogin,
  });

  final int slot;
  final bool needsInteractiveLogin;
}
