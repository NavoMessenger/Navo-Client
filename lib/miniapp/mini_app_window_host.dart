//
//  mini_app_window_host.dart
//
//  Main-window side: create desktop Mini App windows and handle child IPC.
//

import 'dart:async';
import 'dart:convert';

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app/app_navigator.dart';
import '../app/independent_surface_owner.dart';
import '../chat/link_handler.dart';
import '../tdlib/td_client.dart';
import '../theme/app_theme.dart';
import '../theme/glass_surface_style.dart';
import '../theme/theme_controller.dart';
import 'mini_app_operations.dart';
import 'mini_app_page.dart';
import 'mini_app_window_protocol.dart';

/// Opens Mini Apps in separate OS windows and bridges TDLib / navigation.
class MiniAppWindowHost {
  MiniAppWindowHost._();

  static final MiniAppWindowHost instance = MiniAppWindowHost._();

  static bool get isSupported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.macOS ||
          defaultTargetPlatform == TargetPlatform.windows);

  var _initialized = false;
  Future<void>? _initializing;
  final _windows = <String, _TrackedMiniAppWindow>{};
  final _opening = <String, Completer<bool>>{};
  final _contentOpening = <String, Completer<bool>>{};
  final _windowIdByLaunchKey = <String, String>{};
  final _launchKeyByWindowId = <String, String>{};
  final _openByLaunchKey = <String, Future<bool>>{};
  Future<void>? _closeAllInFlight;
  var _windowGeneration = 0;
  var _ownerGeneration = -1;
  var _closingAll = false;
  var _shuttingDown = false;
  String? _lastOpenFailureStage;

  int get activeWindowCount => _windows.length;
  String? get lastOpenFailureStage => _lastOpenFailureStage;

  void beginShutdown() {
    _shuttingDown = true;
    _windowGeneration += 1;
  }

  void invalidateOwner(int generation) {
    _ownerGeneration = generation;
    _windowGeneration += 1;
  }

  int _latestGlassTint = 50;
  String _latestGlassPerformance = 'auto';

  Future<void> updateGlassAppearance(
    int tint, {
    String performanceMode = 'auto',
  }) async {
    _latestGlassTint = tint;
    _latestGlassPerformance = performanceMode;
    await Future.wait([
      for (final id in _windows.keys.toList()) _updateWindowGlass(id, tint),
    ]);
  }

  Future<void> _updateWindowGlass(String id, int tint) async {
    try {
      await WindowController.fromWindowId(
        id,
      ).invokeMethod<void>('updateGlassAppearance', {
        'glassTint': tint,
        'glassPerformanceMode': _latestGlassPerformance,
        'brandColor': AppTheme.brand.toARGB32(),
      });
    } catch (_) {
      // Window teardown can race with a presentation-only update.
    }
  }

  Future<void> ensureInitialized() async {
    if (_initialized || !isSupported) return;
    final current = _initializing;
    if (current != null) return current;
    final task = () async {
      const channel = WindowMethodChannel(
        kMiniAppHostChannel,
        mode: ChannelMode.unidirectional,
      );
      await channel.setMethodCallHandler(_onChildCall);
      // Title-bar / native close removes the child from MultiWindowManager —
      // reconcile so TDLib closeWebApp still runs. Host lives for the process.
      // ignore: cancel_subscriptions
      onWindowsChanged.listen((_) {
        unawaited(_reconcileClosedWindows());
      });
      _initialized = true;
    }();
    _initializing = task;
    try {
      await task;
    } finally {
      if (identical(_initializing, task)) _initializing = null;
    }
  }

  Future<void> _reconcileClosedWindows() async {
    if (_windows.isEmpty) return;
    try {
      // A window created during getAll() is absent from that snapshot.
      final candidates = _windows.keys.toList();
      final alive = await WindowController.getAll();
      final aliveIds = {for (final c in alive) c.windowId};
      final gone = candidates.where((id) => !aliveIds.contains(id)).toList();
      for (final id in gone) {
        final tracked = _untrackWindow(id);
        if (tracked == null) continue;
        await _closeWebApp({
          'kind': tracked.launch.kind.name,
          'launchId': tracked.launch.launchId,
        }, tracked: tracked);
      }
    } catch (_) {}
  }

  Future<dynamic> _onChildCall(MethodCall call) async {
    final args = call.arguments;
    final map = args is Map
        ? Map<String, dynamic>.from(
            args.map((k, v) => MapEntry(k.toString(), v)),
          )
        : <String, dynamic>{};
    switch (call.method) {
      case 'windowReady':
        final windowId = map['windowId']?.toString() ?? '';
        _opening.remove(windowId)?.complete(true);
        return null;
      case 'contentReady':
        final windowId = map['windowId']?.toString() ?? '';
        _contentOpening.remove(windowId)?.complete(true);
        return null;
      case 'closeWebApp':
        await _closeWebApp(map);
        return null;
      case 'checkoutLink':
        final uri = Uri.tryParse(map['url']?.toString() ?? '');
        if (!_isActiveOwner(map) ||
            uri == null ||
            uri.scheme != 'https' ||
            uri.host.isEmpty ||
            uri.userInfo.isNotEmpty) {
          return false;
        }
        return launchUrl(uri, mode: LaunchMode.externalApplication);
      case 'miniAppOperation':
        final owner = _trackedForMap(map);
        if (owner == null || !_isActiveOwner(map)) return null;
        final operations = owner.operations ??= MiniAppOperations(
          TdClient.shared,
          owner.clientId,
          owner.launch.botUserId,
          () => identical(_trackedForMap(map), owner) && _isActiveOwner(map),
        );
        try {
          final data =
              jsonDecode(map['payload'] as String) as Map<String, dynamic>;
          return jsonEncode(
            await operations.call(map['action'] as String, data),
          );
        } catch (_) {
          return null;
        }
      case 'sendWebAppData':
        return _sendWebAppData(map);
      case 'openLink':
        if (_isActiveOwner(map)) {
          await _openLink(map['url']?.toString() ?? '');
        }
        return null;
      case 'initFailed':
        // Never rebuild or redirect a failed desktop helper. The caller keeps
        // the main UI interactive and presents the localized retry affordance.
        final windowId = map['windowId']?.toString() ?? '';
        _opening.remove(windowId)?.complete(false);
        _contentOpening.remove(windowId)?.complete(false);
        return null;
      case 'windowClosed':
        final windowId = map['windowId']?.toString() ?? '';
        _opening.remove(windowId)?.complete(false);
        _contentOpening.remove(windowId)?.complete(false);
        await _closeWebApp(map);
        _untrackWindow(windowId);
        return null;
      default:
        throw MissingPluginException(call.method);
    }
  }

  Future<void> _closeWebApp(
    Map<String, dynamic> map, {
    _TrackedMiniAppWindow? tracked,
  }) async {
    final launchId = map['launchId'];
    final kindName = map['kind']?.toString();
    if (kindName != MiniAppLaunchKind.session.name) return;
    int? id;
    if (launchId is int) {
      id = launchId;
    } else if (launchId is num) {
      id = launchId.toInt();
    } else if (launchId is String) {
      id = int.tryParse(launchId);
    }
    if (id == null) return;
    final owner = tracked ?? _trackedForMap(map);
    final clientId = owner?.clientId;
    if (clientId == null) return;
    if (owner!.webAppClosed) return;
    owner.webAppClosed = true;
    try {
      await TdClient.shared.queryTo(
        {'@type': 'closeWebApp', 'web_app_launch_id': id.toString()},
        clientId,
        timeout: const Duration(seconds: 2),
      );
    } catch (_) {}
  }

  Future<bool> _sendWebAppData(Map<String, dynamic> map) async {
    final owner = _trackedForMap(map);
    final data = map['data'];
    if (owner == null ||
        !_isActiveOwner(map) ||
        !owner.launch.canSendData ||
        owner.sending ||
        data is! String ||
        data.isEmpty ||
        utf8.encode(data).length > 4096) {
      return false;
    }
    owner.sending = true;
    try {
      await TdClient.shared.queryTo(
        owner.launch.sendRequest(data),
        owner.clientId,
        timeout: const Duration(seconds: 10),
      );
      return true;
    } catch (_) {
      owner.sending = false;
      return false;
    }
  }

  _TrackedMiniAppWindow? _trackedForMap(Map<String, dynamic> map) {
    final windowId = map['windowId']?.toString() ?? '';
    return windowId.isEmpty ? null : _windows[windowId];
  }

  bool _isActiveOwner(Map<String, dynamic> map) {
    final owner = _trackedForMap(map);
    return owner != null &&
        owner.ownerGeneration == _ownerGeneration &&
        owner.accountSlot == TdClient.shared.activeSlot &&
        owner.clientId == TdClient.shared.clientId(owner.accountSlot);
  }

  Future<void> _openLink(String url) async {
    if (url.isEmpty) return;
    final context = appNavigatorKey.currentContext;
    if (context != null && context.mounted) {
      await openLink(context, url);
      return;
    }
    await _externalFallback(url);
  }

  /// Opens a dedicated OS window. Returns `false` if creation failed.
  Future<bool> open(
    BuildContext context,
    MiniAppLaunchArgs launch, {
    required IndependentSurfaceOwner owner,
  }) async {
    _lastOpenFailureStage = null;
    if (!isSupported || _closingAll || _shuttingDown) return false;
    if (_ownerGeneration < 0) _ownerGeneration = owner.generation;
    await ensureInitialized();
    if (!context.mounted || _closingAll || _shuttingDown) return false;
    final accountSlot = owner.accountSlot;
    final clientId = owner.clientId;
    if (!_isCurrentOwner(owner)) {
      _recordOpenFailure('miniApp.staleAccount');
      return false;
    }
    final generation = _windowGeneration;
    final launchKey = _launchKey(launch, accountSlot);
    final existingWindowId = _windowIdByLaunchKey[launchKey];
    if (existingWindowId != null) {
      try {
        await WindowController.fromWindowId(existingWindowId).show();
        _lastOpenFailureStage = null;
        return true;
      } catch (_) {
        final tracked = _untrackWindow(existingWindowId);
        if (tracked != null) {
          await _closeWebApp({
            'kind': tracked.launch.kind.name,
            'launchId': tracked.launch.launchId,
          }, tracked: tracked);
        }
        try {
          await WindowController.fromWindowId(existingWindowId).close();
        } catch (_) {}
      }
    }
    final inFlight = _openByLaunchKey[launchKey];
    if (inFlight != null) return inFlight;
    if (!context.mounted ||
        _closingAll ||
        _shuttingDown ||
        generation != _windowGeneration) {
      _recordOpenFailure('miniApp.staleAccount');
      return false;
    }

    final task = _createWindow(
      context,
      launch,
      launchKey,
      generation,
      accountSlot,
      clientId,
      owner,
    );
    _openByLaunchKey[launchKey] = task;
    try {
      return await task;
    } finally {
      if (identical(_openByLaunchKey[launchKey], task)) {
        unawaited(_openByLaunchKey.remove(launchKey));
      }
    }
  }

  Future<bool> _createWindow(
    BuildContext context,
    MiniAppLaunchArgs launch,
    String launchKey,
    int generation,
    int accountSlot,
    int clientId,
    IndependentSurfaceOwner owner,
  ) async {
    if (!context.mounted) return false;

    var themeModeName = 'system';
    try {
      final theme = Provider.of<ThemeController>(context, listen: false);
      themeModeName = switch (theme.themeMode) {
        ThemeMode.light => 'light',
        ThemeMode.dark => 'dark',
        ThemeMode.system => 'system',
      };
    } catch (_) {
      themeModeName = Theme.brightnessOf(context) == Brightness.dark
          ? 'dark'
          : 'light';
    }

    final windowArgs = MiniAppWindowArgs(
      launch: launch,
      themeMode: themeModeName,
      localeTag: Intl.getCurrentLocale(),
      glassTint: _latestGlassTint = glassPreferredTintOf(context),
      glassPerformanceMode: _latestGlassPerformance =
          glassPreferredPerformanceModeOf(context).name,
      brandColor: AppTheme.brand.toARGB32(),
    );
    WindowController? controller;
    String? createdWindowId;
    var stage = 'miniApp.createWindow';
    try {
      controller = await WindowController.create(
        WindowConfiguration(arguments: windowArgs.encode()),
      );
      final windowId = controller.windowId;
      createdWindowId = windowId;
      final ready = Completer<bool>();
      final contentReady = Completer<bool>();
      _trackWindow(
        windowId,
        launch,
        launchKey,
        accountSlot,
        clientId,
        owner.generation,
      );
      _opening[windowId] = ready;
      _contentOpening[windowId] = contentReady;
      stage = 'miniApp.createWindow';
      await controller.show();
      // Creating an OS window only proves that the native shell started.  A
      // missing child-engine plugin registration used to leave a blank window
      // here while reporting success to the caller.  Wait for the child Dart
      // entrypoint to acknowledge that it parsed the launch arguments.
      stage = 'miniApp.waitReady';
      final opened = await ready.future.timeout(
        const Duration(seconds: 5),
        onTimeout: () => false,
      );
      _opening.remove(windowId);
      if (!opened) throw StateError('Mini App child not ready');
      await _updateWindowGlass(windowId, _latestGlassTint);
      stage = 'miniApp.waitContentReady';
      // The first mounted WebView frame acknowledges launch. The remote
      // document may take arbitrarily longer or follow multiple redirects.
      final contentOpened = await contentReady.future.timeout(
        const Duration(seconds: 5),
        onTimeout: () => false,
      );
      _contentOpening.remove(windowId);
      final stale =
          _closingAll ||
          _shuttingDown ||
          generation != _windowGeneration ||
          !_isCurrentOwner(owner) ||
          TdClient.shared.activeSlot != accountSlot ||
          TdClient.shared.clientId(accountSlot) != clientId;
      if (contentOpened && !stale) {
        _lastOpenFailureStage = null;
        return true;
      }
      _recordOpenFailure(stale ? 'miniApp.staleAccount' : stage);
      final tracked = _untrackWindow(windowId);
      if (tracked != null) {
        await _closeWebApp({
          'kind': tracked.launch.kind.name,
          'launchId': tracked.launch.launchId,
        }, tracked: tracked);
      }
      try {
        await controller.close();
      } catch (_) {}
      return false;
    } catch (_) {
      _recordOpenFailure(stage);
      if (createdWindowId != null) {
        final opening = _opening.remove(createdWindowId);
        if (opening != null && !opening.isCompleted) opening.complete(false);
        final contentOpening = _contentOpening.remove(createdWindowId);
        if (contentOpening != null && !contentOpening.isCompleted) {
          contentOpening.complete(false);
        }
        final tracked = _untrackWindow(createdWindowId);
        if (tracked != null) {
          await _closeWebApp({
            'kind': tracked.launch.kind.name,
            'launchId': tracked.launch.launchId,
          }, tracked: tracked);
        }
      }
      try {
        await controller?.close();
      } catch (_) {}
      return false;
    }
  }

  void _recordOpenFailure(String stage) {
    _lastOpenFailureStage = stage;
    if (kDebugMode) debugPrint('[mini-app-window] open failed stage=$stage');
  }

  bool _isCurrentOwner(IndependentSurfaceOwner owner) =>
      !_shuttingDown &&
      owner.generation == _ownerGeneration &&
      owner.accountSlot == TdClient.shared.activeSlot &&
      owner.clientId == TdClient.shared.clientId(owner.accountSlot);

  /// Closes every tracked child window exactly once per invocation. Concurrent
  /// callers share the same teardown so AppShutdown and memory-pressure cleanup
  /// cannot race one another.
  Future<void> closeAll() {
    final current = _closeAllInFlight;
    if (current != null) return current;
    late final Future<void> task;
    task = _closeAllWindows().whenComplete(() {
      if (identical(_closeAllInFlight, task)) _closeAllInFlight = null;
    });
    _closeAllInFlight = task;
    return task;
  }

  Future<void> _closeAllWindows() async {
    if (!isSupported) return;
    _closingAll = true;
    _windowGeneration += 1;
    try {
      await _closeTrackedSnapshot();

      // Any create already past WindowController.create observes the generation
      // change, closes itself, and completes within its existing 5 s ready bound.
      final openingTasks = _openByLaunchKey.values.toList(growable: false);
      for (final task in openingTasks) {
        try {
          await task.timeout(const Duration(seconds: 6));
        } catch (_) {}
      }
      if (_windows.isNotEmpty) await _closeTrackedSnapshot();
    } finally {
      _closingAll = false;
    }
  }

  Future<void> _closeTrackedSnapshot() async {
    final entries = Map<String, _TrackedMiniAppWindow>.of(
      _windows,
    ).entries.toList(growable: false);
    for (final entry in entries) {
      final windowId = entry.key;
      final opening = _opening.remove(windowId);
      if (opening != null && !opening.isCompleted) opening.complete(false);
      final contentOpening = _contentOpening.remove(windowId);
      if (contentOpening != null && !contentOpening.isCompleted) {
        contentOpening.complete(false);
      }
      final tracked = _untrackWindow(windowId) ?? entry.value;
      try {
        await _closeWebApp({
          'kind': tracked.launch.kind.name,
          'launchId': tracked.launch.launchId,
        }, tracked: tracked).timeout(const Duration(seconds: 2));
      } catch (_) {}
      try {
        await WindowController.fromWindowId(
          windowId,
        ).close().timeout(const Duration(seconds: 2));
      } catch (_) {}
    }
  }

  String _launchKey(MiniAppLaunchArgs launch, int accountSlot) => jsonEncode([
    accountSlot,
    launch.kind.name,
    launch.botUserId,
    launch.launchId,
    launch.url,
    launch.buttonText,
    launch.title,
  ]);

  void _trackWindow(
    String windowId,
    MiniAppLaunchArgs launch,
    String launchKey,
    int accountSlot,
    int clientId,
    int ownerGeneration,
  ) {
    _windows[windowId] = _TrackedMiniAppWindow(
      launch: launch,
      accountSlot: accountSlot,
      clientId: clientId,
      ownerGeneration: ownerGeneration,
    );
    _windowIdByLaunchKey[launchKey] = windowId;
    _launchKeyByWindowId[windowId] = launchKey;
  }

  _TrackedMiniAppWindow? _untrackWindow(String windowId) {
    final launchKey = _launchKeyByWindowId.remove(windowId);
    if (launchKey != null && _windowIdByLaunchKey[launchKey] == windowId) {
      _windowIdByLaunchKey.remove(launchKey);
    }
    return _windows.remove(windowId);
  }

  Future<void> _externalFallback(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    for (final mode in const [
      LaunchMode.externalApplication,
      LaunchMode.platformDefault,
    ]) {
      try {
        if (await launchUrl(uri, mode: mode)) return;
      } catch (_) {}
    }
  }
}

class _TrackedMiniAppWindow {
  _TrackedMiniAppWindow({
    required this.launch,
    required this.accountSlot,
    required this.clientId,
    required this.ownerGeneration,
  });

  final MiniAppLaunchArgs launch;
  final int accountSlot;
  final int clientId;
  final int ownerGeneration;
  bool webAppClosed = false;
  bool sending = false;
  MiniAppOperations? operations;
}

/// Child → main IPC client (used inside the Mini App window engine).
class MiniAppWindowClient {
  MiniAppWindowClient({required this.windowId});

  final String windowId;
  static const _channel = WindowMethodChannel(
    kMiniAppHostChannel,
    mode: ChannelMode.unidirectional,
  );

  Future<T?> _invoke<T>(String method, Map<String, dynamic> arguments) {
    return _channel.invokeMethod<T>(method, arguments);
  }

  Future<void> closeWebApp(MiniAppLaunchArgs args) => _invoke('closeWebApp', {
    'windowId': windowId,
    'kind': args.kind.name,
    'launchId': args.launchId,
  });

  Future<void> windowReady() => _invoke('windowReady', {'windowId': windowId});

  Future<void> contentReady() =>
      _invoke('contentReady', {'windowId': windowId});

  Future<Map<String, dynamic>> operation(
    String action,
    Map<String, dynamic> data,
  ) async {
    final result = await _invoke<String>('miniAppOperation', {
      'windowId': windowId,
      'action': action,
      'payload': jsonEncode(data),
    });
    if (result == null) throw StateError('Mini App operation failed');
    return jsonDecode(result) as Map<String, dynamic>;
  }

  Future<bool> checkoutLink(String url) async =>
      await _invoke<bool>('checkoutLink', {'windowId': windowId, 'url': url}) ??
      false;

  Future<bool> sendWebAppData(String data) async =>
      await _invoke<bool>('sendWebAppData', {
        'windowId': windowId,
        'data': data,
      }) ??
      false;

  Future<void> openLink(String url) =>
      _invoke('openLink', {'url': url, 'windowId': windowId});

  Future<void> initFailed(String url) =>
      _invoke('initFailed', {'windowId': windowId, 'url': url});

  Future<void> windowClosed(MiniAppLaunchArgs args) => _invoke('windowClosed', {
    'windowId': windowId,
    'kind': args.kind.name,
    'launchId': args.launchId,
  });
}
