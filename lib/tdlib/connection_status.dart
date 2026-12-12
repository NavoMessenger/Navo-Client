import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:navo/l10n/app_localizations.dart';

import 'json_helpers.dart';
import 'network_path_reporter.dart';
import 'td_client.dart';

enum TdConnectionKind {
  unknown,
  waitingForNetwork,
  connectingToProxy,
  connecting,
  updating,
  ready,
}

/// OS events report routes. Only TDLib reports connection health.
class ConnectionStatus extends ChangeNotifier {
  ConnectionStatus._();
  static final ConnectionStatus shared = ConnectionStatus._();
  final TdClient _client = TdClient.shared;
  final Connectivity _connectivity = Connectivity();
  StreamSubscription<Map<String, dynamic>>? _tdSub;
  StreamSubscription<List<ConnectivityResult>>? _netSub;
  StreamSubscription<int>? _clientCreatedSub;
  StreamSubscription<int>? _activeClientSub;
  late final NetworkPathReporter _paths = NetworkPathReporter(
    read: _readPath,
    clients: () => [
      for (final slot in _client.configuredSlots)
        if (_client.clientId(slot) case final int id) id,
    ],
    report: (id, type) async {
      await _client.queryTo({
        '@type': 'setNetworkType',
        'type': {'@type': type},
      }, id);
    },
    changed: notifyListeners,
    onError: _logError,
  );
  TdConnectionKind _tdState = TdConnectionKind.unknown;
  Timer? _resumeOverlayTimer;
  DateTime? _resumeOverlayGraceUntil;

  TdConnectionKind get state => _tdState;
  bool get isReady => state == TdConnectionKind.ready;
  bool get isProxyConnected => isReady || state == TdConnectionKind.updating;
  int get pathGeneration => _paths.generation;
  bool get hasTitleOverlay => titleOverlay != null;
  bool get overlayOpensProxy =>
      state == TdConnectionKind.connecting ||
      state == TdConnectionKind.connectingToProxy;

  String? get titleOverlay {
    final until = _resumeOverlayGraceUntil;
    if (until != null &&
        DateTime.now().isBefore(until) &&
        state != TdConnectionKind.waitingForNetwork) {
      return null;
    }
    return switch (state) {
      TdConnectionKind.waitingForNetwork => AppStrings.t(
        AppStringKeys.connectionWaitingForNetwork,
      ),
      TdConnectionKind.updating => AppStrings.t(
        AppStringKeys.connectionUpdating,
      ),
      TdConnectionKind.connectingToProxy => AppStrings.t(
        AppStringKeys.connectionConnectingToProxy,
      ),
      TdConnectionKind.connecting || TdConnectionKind.unknown => AppStrings.t(
        AppStringKeys.connectionConnecting,
      ),
      TdConnectionKind.ready => null,
    };
  }

  Future<void> ensureStarted() async {
    if (_tdSub != null) return;
    _tdSub = _client.subscribe(types: const {'updateConnectionState'}).listen((
      update,
    ) {
      if (update.type == 'updateConnectionState') {
        _setTdState(_parse(update.obj('state')?.type ?? ''));
      }
    });
    _clientCreatedSub = _client.onClientCreated.listen(_paths.clientCreated);
    _activeClientSub = _client.onActiveClientChanged.listen((id) {
      _tdState = _parse(_client.latestConnectionStateType(id) ?? '');
      _resumeOverlayGraceUntil = null;
      // Same state, different owner: reset consumers' account-scoped timers.
      notifyListeners();
    });
    _setTdState(
      _parse(_client.latestConnectionStateType(_client.requestClientId) ?? ''),
    );
    _netSub = _connectivity.onConnectivityChanged.listen(
      (_) => unawaited(_paths.readEvent()),
      onError: _logError,
    );
    await _paths.refresh();
  }

  Future<NetworkPath> _readPath() async {
    final results = await _connectivity.checkConnectivity();
    return pathFromConnectivity(
      results,
      vpnFingerprint: await _vpnFingerprint(),
    );
  }

  /// All platforms use the macOS mapping; Apple VPN data only enriches identity.
  @visibleForTesting
  static NetworkPath pathFromConnectivity(
    List<ConnectivityResult> results, {
    String vpnFingerprint = '',
  }) {
    final offline =
        results.isEmpty || results.every((r) => r == ConnectivityResult.none);
    final type = offline
        ? 'networkTypeNone'
        : results.contains(ConnectivityResult.wifi) ||
              results.contains(ConnectivityResult.ethernet)
        ? 'networkTypeWiFi'
        : results.contains(ConnectivityResult.mobile)
        ? 'networkTypeMobile'
        : 'networkTypeOther';
    final transports =
        results
            .where((r) => r != ConnectivityResult.none)
            .map((r) => r.name)
            .toSet()
            .toList()
          ..sort();
    return NetworkPath(
      type,
      offline ? '' : '${transports.join(",")}:$vpnFingerprint',
    );
  }

  // Background status belongs to TDLib; only retire the UI grace timer here.
  void setAppBackgrounded(bool value) {
    if (!value) return;
    _resumeOverlayTimer?.cancel();
    _resumeOverlayGraceUntil = null;
  }

  void handleAppResumed() {
    if (isReady) {
      _resumeOverlayTimer?.cancel();
      _resumeOverlayGraceUntil = DateTime.now().add(
        const Duration(milliseconds: 1500),
      );
      _resumeOverlayTimer = Timer(const Duration(milliseconds: 1500), () {
        _resumeOverlayGraceUntil = null;
        notifyListeners();
      });
    }
    unawaited(_refreshAfterResume());
  }

  Future<void> handleSystemWake() => _refreshAfterResume();

  Future<void> _refreshAfterResume() => _paths.refresh(
    reassert: {
      if (!isReady && _client.requestClientId != 0) _client.requestClientId,
    },
  );

  void _setTdState(TdConnectionKind next) {
    if (_tdState == next) return;
    _tdState = next;
    if (kDebugMode) debugPrint('[network] state=${next.name}');
    notifyListeners();
  }

  static void _logError(Object error) {
    if (kDebugMode) debugPrint('[network] ${error.runtimeType}');
  }

  @override
  void dispose() {
    _tdSub?.cancel();
    _netSub?.cancel();
    _clientCreatedSub?.cancel();
    _activeClientSub?.cancel();
    _resumeOverlayTimer?.cancel();
    _paths.dispose();
    super.dispose();
  }

  /// Best-effort active tunnel fingerprint. Idle macOS `utun*` stubs usually
  /// have only link-local addresses; real VPNs assign a global/unicast addr.
  static Future<String> _vpnFingerprint() async {
    if (kIsWeb) return '';
    // connectivity_plus reports VPN as a first-class ConnectivityResult on
    // Android, Windows and Linux. Enumerating every interface on each event is
    // redundant there and was particularly noisy on Android devices.
    if (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.linux) {
      return '';
    }
    try {
      final ifaces = await NetworkInterface.list();
      final keys = <String>[];
      for (final iface in ifaces) {
        final name = iface.name.toLowerCase();
        final tunnel =
            name.startsWith('utun') ||
            name.startsWith('tun') ||
            name.startsWith('tap') ||
            name.startsWith('ppp') ||
            name.startsWith('ipsec') ||
            name.startsWith('wg') ||
            name.contains('wireguard') ||
            name.contains('tailscale');
        if (!tunnel) continue;
        for (final addr in iface.addresses) {
          if (addr.isLoopback) continue;
          if (addr.type == InternetAddressType.IPv6 &&
              addr.address.toLowerCase().startsWith('fe80:')) {
            continue;
          }
          keys.add('$name=${addr.address}');
        }
      }
      keys.sort();
      return keys.join('|');
    } catch (error) {
      _logError(error);
      rethrow;
    }
  }

  static TdConnectionKind _parse(String type) {
    return switch (type) {
      'connectionStateReady' => TdConnectionKind.ready,
      'connectionStateUpdating' => TdConnectionKind.updating,
      'connectionStateConnecting' => TdConnectionKind.connecting,
      'connectionStateConnectingToProxy' => TdConnectionKind.connectingToProxy,
      'connectionStateWaitingForNetwork' => TdConnectionKind.waitingForNetwork,
      _ => TdConnectionKind.unknown,
    };
  }
}
